import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { Subject } from 'rxjs'
import { createActor } from 'xstate'

import { execConsumerMachine, streamConsumerMachine } from '../src/consumers.js'
import type { Consumer, Envelope } from '../src/types.js'

const envelope = (id: string, type = 'agent.state'): Envelope => ({
  v: 1,
  type,
  key: type,
  source: 'test',
  ts: Date.now(),
  id,
  data: null
})

// a child that has not written yet is not a failure
const read = (path: string): string => {
  try {
    return readFileSync(path, 'utf8')
  } catch {
    return ''
  }
}

const waitFor = async (check: () => boolean, what: string): Promise<void> => {
  for (let attempt = 0; attempt < 150; attempt += 1) {
    if (check()) return
    await new Promise((resolve) => setTimeout(resolve, 20))
  }
  throw new Error(`never: ${what}`)
}

test('stream consumer: its own slice of the stream reaches the child, after the replay', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-stream-'))
  const out = join(dir, 'stream.ndjson')
  const consumer: Consumer = { name: 'stream', events: ['agent.*'], kind: 'stream', command: ['/bin/sh', '-c', `cat >> ${out}`] }
  const events = new Subject<Envelope>()
  const actor = createActor(streamConsumerMachine, {
    input: { consumer, events, replay: () => [envelope('retained')] }
  })
  actor.start()
  try {
    events.next(envelope('live'))
    // the pattern keeps the theme event out of this consumer
    events.next(envelope('theme', 'theme.changed'))
    await waitFor(() => read(out).includes('"live"'), 'the live event in the child')
    const body = read(out)
    assert.equal(body.includes('"retained"'), true)
    assert.equal(body.includes('"theme"'), false)
  } finally {
    actor.send({ type: 'stop' })
  }
})

test('stream consumer: a child that exits earns a delay and is restarted', async () => {
  const consumer: Consumer = { name: 'flaky', events: ['*'], kind: 'stream', command: ['/bin/sh', '-c', 'exit 0'] }
  const events = new Subject<Envelope>()
  const actor = createActor(streamConsumerMachine, {
    input: { consumer, events, replay: () => [], timing: { baseMs: 40, ceilingMs: 80, resetMs: 10_000 } }
  })
  actor.start()
  try {
    await waitFor(() => actor.getSnapshot().context.attempt >= 3, 'three failures')
    const context = actor.getSnapshot().context
    assert.equal(context.delay <= 80, true)
    assert.equal(context.delay >= 40, true)
  } finally {
    actor.send({ type: 'stop' })
  }
})

test('exec consumer: one process at a time, the retained state first, its pattern only', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-exec-'))
  const out = join(dir, 'exec.ndjson')
  const consumer: Consumer = { name: 'exec', events: ['agent.*'], kind: 'exec', command: ['/bin/sh', '-c', `cat >> ${out}`] }
  const events = new Subject<Envelope>()
  const actor = createActor(execConsumerMachine, {
    input: { consumer, events, replay: () => [envelope('retained')] }
  })
  actor.start()
  try {
    events.next(envelope('live-1'))
    events.next(envelope('live-2'))
    events.next(envelope('theme', 'theme.changed'))
    await waitFor(() => read(out).includes('"live-2"'), 'both live events')
    const ids = [...read(out).matchAll(/"id":"([^"]+)"/g)].map((match) => match[1])
    assert.deepEqual(ids, ['retained', 'live-1', 'live-2'])
  } finally {
    actor.send({ type: 'stop' })
  }
})
