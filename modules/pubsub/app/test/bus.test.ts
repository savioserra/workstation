import assert from 'node:assert/strict'
import { existsSync, mkdtempSync, readFileSync } from 'node:fs'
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

const until = async (check: () => boolean, what: string): Promise<void> => {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    if (check()) return
    await new Promise((resolve) => setTimeout(resolve, 20))
  }
  throw new Error(`never: ${what}`)
}

// the bus claims its path before it binds: the claim settles, then the socket
const bound = (socket: string): Promise<void> => until(() => existsSync(socket), 'the bus socket')

const publish = (socket: string, payload: unknown): Promise<void> =>
  new Promise((resolve, reject) => {
    const client = connect(socket, () => client.end(`${JSON.stringify(payload)}\n`))
    client.on('close', () => resolve())
    client.on('error', reject)
  })

// a subscriber connection: the lines the bus writes to it
const subscriber = (socket: string, patterns: string[]): { lines: () => string; close: () => void } => {
  const received: string[] = []
  const client = connect(socket)
  client.setEncoding('utf8')
  client.on('data', (chunk: string) => {
    received.push(chunk)
  })
  client.write(`${JSON.stringify({ subscribe: patterns })}\n`)

  return { lines: () => received.join(''), close: () => client.destroy() }
}

const bus = (dir: string, socket: string): Bus =>
  new Bus({ socket, stateDir: join(dir, 'state'), historyDays: 1, memoryLimit: 16 })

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

test('bus: a subscriber reads its own patterns, a repeated id once', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-bus-'))
  const socket = join(dir, 'pubsub.sock')
  const running = bus(dir, socket)
  running.start()
  await bound(socket)
  try {
    const watcher = subscriber(socket, ['agent.*'])
    await publish(socket, { type: 'agent.state', source: 'test', id: 'warm', data: null })
    await until(() => watcher.lines().includes('"warm"'), 'the subscription')

    await publish(socket, { type: 'agent.state', source: 'test', id: 'first', data: { state: 'working' } })
    await publish(socket, { type: 'agent.state', source: 'test', id: 'first', data: { state: 'working' } })
    await publish(socket, { type: 'theme.changed', source: 'test', id: 'second', data: { name: 'dark' } })
    await until(() => watcher.lines().includes('"first"'), 'the first event')

    const body = watcher.lines()
    assert.equal(body.split('"first"').length - 1, 1)
    assert.equal(body.includes('"second"'), false)
    watcher.close()
  } finally {
    running.stop()
  }
})

test('bus: a subscriber that attaches to a restarted bus is replayed the retained state', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-replay-'))
  const socket = join(dir, 'pubsub.sock')

  const first = bus(dir, socket)
  first.start()
  await bound(socket)
  await publish(socket, { type: 'theme.changed', source: 'test', id: 'kept', data: { name: 'light' } })
  first.stop()

  const second = bus(dir, socket)
  second.start()
  await bound(socket)
  try {
    const watcher = subscriber(socket, ['theme.changed'])
    await until(() => watcher.lines().includes('"kept"'), 'the retained state')
    watcher.close()
  } finally {
    second.stop()
  }
})

test('bus: a subscriber reads the retained state on attach and only its patterns', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-sub-'))
  const socket = join(dir, 'pubsub.sock')
  const running = bus(dir, socket)
  running.start()
  await bound(socket)
  try {
    await publish(socket, { type: 'agent.state', source: 'test', id: 'kept', data: { state: 'working' } })

    const watcher = subscriber(socket, ['agent.*'])
    await until(() => watcher.lines().includes('"kept"'), 'the retained state')
    await publish(socket, { type: 'agent.state', source: 'test', id: 'live', data: { state: 'done' } })
    await publish(socket, { type: 'theme.changed', source: 'test', id: 'other', data: null })
    await until(() => watcher.lines().includes('"live"'), 'the live event')
    await new Promise((resolve) => setTimeout(resolve, 150))
    assert.equal(watcher.lines().includes('"other"'), false)
    watcher.close()
  } finally {
    running.stop()
  }
})
