import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'

import { type CollectorAction, collectorAction } from '../src/collectors.js'

const GENERATION = '/nix/store/00000000-workstation-tmux-adapter/bin/workstation-tmux-adapter'
const EARLIER = '/nix/store/11111111-workstation-tmux-adapter/bin/workstation-tmux-adapter'

const action = (over: { recorded?: string | null; piped: boolean; oldCollector?: boolean }): CollectorAction =>
  collectorAction({
    recorded: over.recorded ?? null,
    generation: GENERATION,
    piped: over.piped,
    oldCollector: over.oldCollector ?? false
  })

test('this generation keeps the collector it recorded on a piped pane', () => {
  assert.equal(action({ recorded: GENERATION, piped: true }), 'skip')
})

test('this generation takes back a pane it recorded whose pipe went away', () => {
  assert.equal(action({ recorded: GENERATION, piped: false }), 'pipe')
})

test('a collector of an earlier generation is replaced by this one', () => {
  assert.equal(action({ recorded: EARLIER, piped: true }), 'pipe')
})

test('a pipe this adapter never recorded is left to its own program', () => {
  assert.equal(action({ recorded: null, piped: true, oldCollector: false }), 'skip')
})

test('a collector of the earlier bridge is adopted', () => {
  assert.equal(action({ recorded: null, piped: true, oldCollector: true }), 'pipe')
})

test('a pane with no pipe and nothing recorded is piped', () => {
  assert.equal(action({ recorded: null, piped: false }), 'pipe')
})

// the pipe itself, against a server of this test's own: what the adapter runs
// on a pane the decision answered 'pipe' for
test('the pipe the decision asks for reaches our command', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'workstation-tmux-'))
  const socket = join(dir, 'server.sock')
  const collected = join(dir, 'collected')
  const home = join(dir, 'home')
  // a server with no configuration of the host's and nothing of its own
  const tmux = (args: string[]): string =>
    execFileSync('tmux', ['-S', socket, '-f', '/dev/null', ...args], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
      env: { ...process.env, HOME: home, TMUX_TMPDIR: dir }
    }).trimEnd()

  try {
    mkdirSync(home, { recursive: true })
    tmux(['new-session', '-d', '-x', '80', '-y', '24', 'sh'])
    const pane = tmux(['list-panes', '-a', '-F', '#{pane_id}'])
    assert.equal(tmux(['display-message', '-p', '-t', pane, '#{pane_pipe}']), '0')
    assert.equal(action({ recorded: null, piped: false }), 'pipe')

    tmux(['pipe-pane', '-O', '-t', pane, `cat >>${collected}`])
    assert.equal(tmux(['display-message', '-p', '-t', pane, '#{pane_pipe}']), '1')

    // the pane's own output, through the pipe the collector would hold
    tmux(['send-keys', '-t', pane, 'printf 7501-REACHED', 'Enter'])
    let seen = ''
    for (let tries = 0; tries < 100 && !seen.includes('7501-REACHED'); tries += 1) {
      await new Promise((resolve) => setTimeout(resolve, 50))
      try {
        seen = readFileSync(collected, 'utf8')
      } catch {
        // the pipe's command has not created the file yet
      }
    }
    assert.match(seen, /7501-REACHED/)
    assert.equal(tmux(['display-message', '-p', '-t', pane, '#{pane_pipe}']), '1')
  } finally {
    try {
      tmux(['kill-server'])
    } catch {
      // a server that never started, or one already gone
    }
    rmSync(dir, { recursive: true, force: true })
  }
})
