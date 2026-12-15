#!/usr/bin/env node
// The bus's two verbs: `run` (the unit) and `publish` (one event, no reply).
import { randomUUID } from 'node:crypto'
import { connect } from 'node:net'
import { join } from 'node:path'

import { Bus } from './bus.js'
import { ENVELOPE_VERSION } from './types.js'

const USAGE = `workstation-pubsub run [--socket <path>] [--state <dir>] [--manifest <path>] [--history-days <n>] [--memory <n>]
workstation-pubsub publish <type> [json] [--key <key>] [--source <name>] [--socket <path>]`

type Args = { positional: string[]; flags: Map<string, string> }

const parseArgs = (argv: string[]): Args => {
  const positional: string[] = []
  const flags = new Map<string, string>()
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index]!
    if (!arg.startsWith('--')) {
      positional.push(arg)
      continue
    }
    const value = argv[index + 1]
    if (value !== undefined && !value.startsWith('--')) {
      flags.set(arg, value)
      index += 1
    } else {
      flags.set(arg, '')
    }
  }

  return { positional, flags }
}

const { positional, flags } = parseArgs(process.argv.slice(2))
const runtimeDir = process.env.XDG_RUNTIME_DIR ?? `/run/user/${process.pid}`
const stateHome = process.env.XDG_STATE_HOME ?? join(process.env.HOME ?? '/', '.local', 'state')
const socket = flags.get('--socket') ?? process.env.WORKSTATION_PUBSUB_SOCKET ?? join(runtimeDir, 'workstation', 'pubsub.sock')
const command = positional[0]

if (command === 'publish') {
  const type = positional[1]
  if (type === undefined) {
    console.error(USAGE)
    process.exit(2)
  }
  let data: unknown = null
  const raw = positional[2]
  if (raw !== undefined) {
    try {
      data = JSON.parse(raw)
    } catch {
      console.error('workstation-pubsub: the payload is not JSON')
      process.exit(2)
    }
  }
  const event = {
    v: ENVELOPE_VERSION,
    type,
    key: flags.get('--key') ?? type,
    source: flags.get('--source') ?? process.env.WORKSTATION_PUBSUB_SOURCE ?? 'cli',
    ts: Date.now(),
    id: randomUUID(),
    data
  }
  // the socket write is the whole contract: no reply, no retry
  const client = connect(socket, () => client.end(`${JSON.stringify(event)}\n`))
  client.on('error', (error: Error) => {
    console.error(`workstation-pubsub: ${socket}: ${error.message}`)
    process.exit(1)
  })
} else if (command === 'run') {
  const bus = new Bus({
    socket,
    stateDir: flags.get('--state') ?? process.env.WORKSTATION_PUBSUB_STATE ?? join(stateHome, 'workstation', 'pubsub'),
    manifest: flags.get('--manifest') ?? process.env.WORKSTATION_PUBSUB_MANIFEST ?? '',
    historyDays: Number(flags.get('--history-days') ?? process.env.WORKSTATION_PUBSUB_HISTORY_DAYS ?? '1'),
    memoryLimit: Number(flags.get('--memory') ?? process.env.WORKSTATION_PUBSUB_MEMORY ?? '512')
  })
  bus.start()
  const stop = (): void => {
    bus.stop()
    process.exit(0)
  }
  process.on('SIGTERM', stop)
  process.on('SIGINT', stop)
} else {
  console.error(USAGE)
  process.exit(2)
}
