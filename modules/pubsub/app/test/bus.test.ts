import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { connect } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'

import { Bus } from '../src/bus.js'
import { matches } from '../src/match.js'
import { EventStore } from '../src/store.js'
import type { Envelope } from '../src/types.js'

const event = (overrides: Partial<Envelope> = {}): Envelope => ({
  v: 1,
  type: 'agent.state',
  key: 'agent.state',
  source: 'test',
  ts: Date.now(),
  id: 'id-1',
  data: null,
  ...overrides
})

const waitFor = async (path: string, needle: string): Promise<string> => {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    const body = readFileSync(path, 'utf8')
    if (body.includes(needle)) return body
    await new Promise((resolve) => setTimeout(resolve, 20))
  }
  throw new Error(`${path} never carried ${needle}`)
}

const countLines = (path: string, needle: string): number =>
  readFileSync(path, 'utf8')
    .split('\n')
    .filter((line) => line.includes(needle)).length

const waitForCount = async (path: string, needle: string, count: number): Promise<void> => {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    if (countLines(path, needle) >= count) return
    await new Promise((resolve) => setTimeout(resolve, 20))
  }
  throw new Error(`${path} never carried ${count} lines of ${needle}`)
}

const until = async (check: () => boolean, what: string): Promise<void> => {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    if (check()) return
    await new Promise((resolve) => setTimeout(resolve, 20))
  }
  throw new Error(`never: ${what}`)
}

const publish = (socket: string, payload: unknown): Promise<void> =>
  new Promise((resolve, reject) => {
    const client = connect(socket, () => client.end(`${JSON.stringify(payload)}\n`))
    client.on('close', () => resolve())
    client.on('error', reject)
  })

test('patterns: exact, prefix and everything', () => {
  assert.equal(matches('agent.state', 'agent.state'), true)
  assert.equal(matches('agent.state', 'agent.update'), false)
  assert.equal(matches('agent.*', 'agent.update'), true)
  assert.equal(matches('agent.*', 'agent.state.detail'), true)
  assert.equal(matches('agent.*', 'theme.changed'), false)
  assert.equal(matches('*', 'anything'), true)
})

test('store: retains the last event per type and bounds the ring', () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-store-'))
  const store = new EventStore({ dir, historyDays: 1, memoryLimit: 2 })
  store.append(event({ id: 'a', ts: 1_000 }))
  store.append(event({ id: 'b', type: 'theme.changed', ts: 2_000 }))
  store.append(event({ id: 'c', ts: 3_000 }))

  assert.deepEqual(
    store.retained(['agent.*', 'theme.changed']).map((kept) => kept.id),
    ['c', 'b']
  )
  assert.equal(store.history().length, 2)
})

test('store: retains the last event per type and key', () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-key-'))
  const store = new EventStore({ dir, historyDays: 1, memoryLimit: 8 })
  store.append(event({ id: 'a', key: '%0', ts: 1_000 }))
  store.append(event({ id: 'b', key: '%1', ts: 2_000 }))
  assert.deepEqual(
    store.retained(['agent.*']).map((kept) => kept.id),
    ['a', 'b']
  )

  store.append(event({ id: 'c', key: '%0', ts: 3_000 }))
  assert.deepEqual(
    store.retained(['agent.*']).map((kept) => kept.id),
    ['c', 'b']
  )
})

test('store: prune drops what left the history window', () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-prune-'))
  const store = new EventStore({ dir, historyDays: 1, memoryLimit: 8 })
  const now = Date.now()
  store.append(event({ id: 'old', ts: now - 2 * 86_400_000 }))
  store.append(event({ id: 'new', ts: now }))
  store.prune(now)

  const body = readFileSync(join(dir, 'events.ndjson'), 'utf8')
  assert.equal(body.includes('"old"'), false)
  assert.equal(body.includes('"new"'), true)
  assert.equal(store.history().length, 1)
})

test('bus: an exec consumer, a stream consumer, wildcards and retained replay', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-bus-'))
  const socket = join(dir, 'pubsub.sock')
  const execOut = join(dir, 'exec.ndjson')
  const streamOut = join(dir, 'stream.ndjson')
  writeFileSync(execOut, '')
  writeFileSync(streamOut, '')
  const manifest = join(dir, 'consumers.json')
  writeFileSync(
    manifest,
    JSON.stringify([
      { name: 'exec', events: ['agent.*'], kind: 'exec', command: ['/bin/sh', '-c', `cat >> ${execOut}`] },
      { name: 'stream', events: ['*'], kind: 'stream', command: ['/bin/sh', '-c', `cat >> ${streamOut}`] }
    ])
  )

  const bus = new Bus({ socket, stateDir: join(dir, 'state'), manifest, historyDays: 1, memoryLimit: 16 })
  bus.start()
  try {
    await publish(socket, { type: 'agent.state', source: 'test', id: 'first', data: { state: 'working' } })
    await publish(socket, { type: 'agent.state', source: 'test', id: 'first', data: { state: 'working' } })
    await publish(socket, { type: 'theme.changed', source: 'test', id: 'second', data: { name: 'dark' } })

    const streamBody = await waitFor(streamOut, '"second"')
    assert.equal(streamBody.includes('"first"'), true)
    assert.equal(streamBody.includes('"second"'), true)

    await waitForCount(execOut, '"first"', 1)
    // the repeated id is dropped once, and the pattern keeps the theme event out
    assert.equal(countLines(execOut, '"first"'), 1)
    assert.equal(readFileSync(execOut, 'utf8').includes('"second"'), false)
  } finally {
    bus.stop()
  }
})

test('bus: a consumer that starts late is replayed the retained state', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-replay-'))
  const socket = join(dir, 'pubsub.sock')
  const out = join(dir, 'exec.ndjson')
  writeFileSync(out, '')
  const manifest = join(dir, 'consumers.json')
  writeFileSync(
    manifest,
    JSON.stringify([{ name: 'exec', events: ['theme.changed'], kind: 'exec', command: ['/bin/sh', '-c', `cat >> ${out}`] }])
  )

  const first = new Bus({ socket, stateDir: join(dir, 'state'), manifest, historyDays: 1, memoryLimit: 16 })
  first.start()
  await publish(socket, { type: 'theme.changed', source: 'test', id: 'kept', data: { name: 'light' } })
  await waitFor(out, '"kept"')
  first.stop()

  const second = new Bus({ socket, stateDir: join(dir, 'state'), manifest, historyDays: 1, memoryLimit: 16 })
  second.start()
  try {
    await waitForCount(out, '"kept"', 2)
  } finally {
    second.stop()
  }
})

test('bus: a subscriber connection reads the retained state and its patterns only', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-sub-'))
  const socket = join(dir, 'pubsub.sock')
  const manifest = join(dir, 'consumers.json')
  writeFileSync(manifest, '[]')

  const bus = new Bus({ socket, stateDir: join(dir, 'state'), manifest, historyDays: 1, memoryLimit: 16 })
  bus.start()
  try {
    await publish(socket, { type: 'agent.state', source: 'test', id: 'kept', data: { state: 'working' } })

    const received: string[] = []
    const client = connect(socket)
    client.setEncoding('utf8')
    client.on('data', (chunk: string) => {
      received.push(chunk)
    })
    client.write(`${JSON.stringify({ subscribe: ['agent.*'] })}\n`)

    await until(() => received.join('').includes('"kept"'), 'the retained state')
    await publish(socket, { type: 'agent.state', source: 'test', id: 'live', data: { state: 'done' } })
    await publish(socket, { type: 'theme.changed', source: 'test', id: 'other', data: null })
    await until(() => received.join('').includes('"live"'), 'the live event')
    await new Promise((resolve) => setTimeout(resolve, 150))
    assert.equal(received.join('').includes('"other"'), false)
    client.destroy()
  } finally {
    bus.stop()
  }
})
