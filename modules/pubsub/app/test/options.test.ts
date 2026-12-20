import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { existsSync, mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { InvalidArgumentError } from 'commander'

import { count } from '../src/options.js'

// the lane hands the cases the very bundle the unit runs
const bundle = process.env.WORKSTATION_PUBSUB_BUNDLE ?? ''

const refusals = ['', '-1', '1.5', '1e3', '0x10', ' 1', 'NaN', 'Infinity', String(Number.MAX_SAFE_INTEGER + 2)]

type Run = { status: number | null; stderr: string; socket: string; state: string }

const run = (args: string[]): Run => {
  assert.notEqual(bundle, '', 'WORKSTATION_PUBSUB_BUNDLE names the bundled main')
  const dir = mkdtempSync(join(tmpdir(), 'pubsub-bounds-'))
  const socket = join(dir, 'pubsub.sock')
  const state = join(dir, 'state')
  // a bus that started would never exit on its own: the timeout makes a
  // regression a failing case instead of a hanging lane
  const seen = spawnSync(process.execPath, [bundle, ...args, '--socket', socket, '--state', state], {
    encoding: 'utf8',
    timeout: 30_000
  })

  return { status: seen.status, stderr: seen.stderr, socket, state }
}

test('count: the nonnegative integers are taken as they stand', () => {
  assert.equal(count('0'), 0)
  assert.equal(count('1'), 1)
  assert.equal(count('512'), 512)
  assert.equal(count(String(Number.MAX_SAFE_INTEGER)), Number.MAX_SAFE_INTEGER)
})

test('count: anything else is commanders own invalid argument', () => {
  for (const value of refusals) {
    assert.throws(
      () => count(value),
      (error: unknown) => {
        assert.ok(error instanceof InvalidArgumentError, `${JSON.stringify(value)}: ${String(error)}`)
        assert.equal(error.message, 'must be a nonnegative integer')

        return true
      },
      JSON.stringify(value)
    )
  }
})

test('run: a negative count is refused before any socket is claimed', () => {
  const seen = run(['run', '--history-days', '-1', '--memory', '1'])

  assert.equal(seen.status, 1)
  assert.match(seen.stderr, /must be a nonnegative integer/)
  assert.equal(existsSync(seen.socket), false)
  assert.equal(existsSync(seen.state), false)
})

test('run: a missing count is refused before any socket is claimed', () => {
  const seen = run(['run', '--history-days', '1'])

  assert.equal(seen.status, 1)
  assert.match(seen.stderr, /required option '--memory <n>' not specified/)
  assert.equal(existsSync(seen.socket), false)
  assert.equal(existsSync(seen.state), false)
})
