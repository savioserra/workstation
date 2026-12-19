import assert from 'node:assert/strict'
import { existsSync, mkdtempSync, readFileSync } from 'node:fs'
import { connect } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'

import { Bus } from '../src/bus.js'
import { runExec, runStream } from '../src/subscribe.js'

// a child that has not written yet is not a failure
const read = (path: string): string => {
  try {
    return readFileSync(path, 'utf8')
  } catch {
    return ''
  }
}

const until = async (check: () => boolean, what: string): Promise<void> => {
  for (let attempt = 0; attempt < 150; attempt += 1) {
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

const ids = (body: string): string[] => [...body.matchAll(/"id":"([^"]+)"/g)].map((match) => match[1] ?? '')

test('exec: one process per event, in publication order, its patterns only', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-exec-'))
  const socket = join(dir, 'pubsub.sock')
  const out = join(dir, 'exec.ndjson')
  const running = new Bus({ socket, stateDir: join(dir, 'state'), historyDays: 1, memoryLimit: 16 })
  running.start()
  await bound(socket)
  try {
    runExec({ socket, patterns: ['agent.*'], command: ['/bin/sh', '-c', `cat >> ${out}`], onClose: () => {} })
    // the subscription lands asynchronously: the first event arrives by replay
    await publish(socket, { type: 'agent.state', source: 'test', id: 'warm', data: null })
    await until(() => read(out).includes('"warm"'), 'the subscription')

    await publish(socket, { type: 'agent.state', source: 'test', id: 'first', data: null })
    await publish(socket, { type: 'agent.state', source: 'test', id: 'second', data: null })
    await publish(socket, { type: 'theme.changed', source: 'test', id: 'theme', data: null })
    await until(() => read(out).includes('"second"'), 'both events')

    assert.deepEqual(ids(read(out)), ['warm', 'first', 'second'])
  } finally {
    running.stop()
  }
})

test('stream: every envelope reaches one long-lived process', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-stream-'))
  const socket = join(dir, 'pubsub.sock')
  const out = join(dir, 'stream.ndjson')
  const running = new Bus({ socket, stateDir: join(dir, 'state'), historyDays: 1, memoryLimit: 16 })
  running.start()
  await bound(socket)
  try {
    runStream({ socket, patterns: ['*'], command: ['/bin/sh', '-c', `cat >> ${out}`], onClose: () => {} })
    await publish(socket, { type: 'agent.state', source: 'test', id: 'warm', data: null })
    await until(() => read(out).includes('"warm"'), 'the subscription')

    await publish(socket, { type: 'agent.state', source: 'test', id: 'first', data: null })
    await publish(socket, { type: 'theme.changed', source: 'test', id: 'theme', data: null })
    await until(() => read(out).includes('"theme"'), 'both events')

    assert.deepEqual(ids(read(out)), ['warm', 'first', 'theme'])
  } finally {
    running.stop()
  }
})
