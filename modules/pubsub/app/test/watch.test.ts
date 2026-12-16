import assert from 'node:assert/strict'
import { PassThrough } from 'node:stream'
import { test } from 'node:test'

import { formatEvent, watchStream } from '../src/watch.js'
import type { Envelope } from '../src/types.js'

const envelope = (overrides: Partial<Envelope> = {}): Envelope => ({
  v: 1,
  type: 'agent.state',
  key: '%0',
  source: 'tmux',
  ts: Date.UTC(2026, 11, 16, 21, 29, 4, 412),
  id: 'id-1',
  data: null,
  ...overrides
})

test('watch: a line carries the time, type, key, source and payload', () => {
  const line = formatEvent(envelope({ data: { state: 'working' } }))

  assert.equal(line, '21:29:04.412  agent.state  %0  tmux  {"state":"working"}')
})

test('watch: an event without a payload carries no trailing data', () => {
  assert.equal(formatEvent(envelope()), '21:29:04.412  agent.state  %0  tmux')
})

test('watch: one line per envelope, a line that is not an envelope is skipped', async () => {
  const input = new PassThrough()
  const output = new PassThrough()
  let body = ''
  output.on('data', (chunk: Buffer) => {
    body += chunk.toString('utf8')
  })
  watchStream(input, output)

  input.write(`${JSON.stringify(envelope({ id: 'a' }))}\n`)
  input.write('not json\n')
  input.write(`${JSON.stringify({ type: 'no-id' })}\n`)
  input.write(`${JSON.stringify(envelope({ id: 'b', type: 'theme.changed', key: 'theme.changed' }))}\n`)
  input.end()
  await new Promise((resolve) => setTimeout(resolve, 50))

  const lines = body.split('\n').filter((line) => line.length > 0)
  assert.equal(lines.length, 2)
  assert.equal(lines[0]?.includes('agent.state'), true)
  assert.equal(lines[1]?.includes('theme.changed'), true)
})
