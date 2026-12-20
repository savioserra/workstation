import assert from 'node:assert/strict'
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
  assert.equal(action({ recorded: GENERATION, piped: false }), 'repipe')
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
