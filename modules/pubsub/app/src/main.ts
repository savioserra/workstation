#!/usr/bin/env node
// The bus's verbs: `run` (the unit), `publish` (one event, no reply) and the
// watch consumer `run --watch` starts.
import { randomUUID } from 'node:crypto'
import { connect } from 'node:net'
import { join } from 'node:path'
import { Command } from 'commander'

import { Bus } from './bus.js'
import { ENVELOPE_VERSION } from './types.js'
import { watchStream } from './watch.js'

const runtimeDir = process.env.XDG_RUNTIME_DIR ?? `/run/user/${process.pid}`
const stateHome = process.env.XDG_STATE_HOME ?? join(process.env.HOME ?? '/', '.local', 'state')

const socketPath = (option: string | undefined): string =>
  option ?? process.env.WORKSTATION_PUBSUB_SOCKET ?? join(runtimeDir, 'workstation', 'pubsub.sock')

const program = new Command()
program.name('workstation-pubsub').description('the workstation pubsub bus')

program
  .command('run')
  .description('the bus: the publishers socket, the retained topics, the consumers')
  .option('--socket <path>', 'the publishers socket')
  .option('--state <dir>', 'the state directory')
  .option('--manifest <path>', 'the consumers manifest')
  .option('--history-days <n>', 'the persisted history window, in days')
  .option('--memory <n>', 'the in-memory history tail')
  .action((options: { socket?: string; state?: string; manifest?: string; historyDays?: string; memory?: string }) => {
      const bus = new Bus({
        socket: socketPath(options.socket),
        stateDir: options.state ?? process.env.WORKSTATION_PUBSUB_STATE ?? join(stateHome, 'workstation', 'pubsub'),
        manifest: options.manifest ?? process.env.WORKSTATION_PUBSUB_MANIFEST ?? '',
        historyDays: Number(options.historyDays ?? process.env.WORKSTATION_PUBSUB_HISTORY_DAYS ?? '1'),
        memoryLimit: Number(options.memory ?? process.env.WORKSTATION_PUBSUB_MEMORY ?? '512')
      })
      bus.start()
      const stop = (): void => {
        bus.stop()
        process.exit(0)
      }
      process.on('SIGTERM', stop)
      process.on('SIGINT', stop)
  })

program
  .command('publish')
  .description('one event to the socket, no reply')
  .argument('<type>', 'the event type')
  .argument('[json]', 'the payload')
  .option('--key <key>', 'the entity the event is about')
  .option('--source <name>', 'the publisher')
  .option('--socket <path>', 'the publishers socket')
  .action((type: string, json: string | undefined, options: { key?: string; source?: string; socket?: string }) => {
    let data: unknown = null
    if (json !== undefined) {
      try {
        data = JSON.parse(json)
      } catch {
        console.error('workstation-pubsub: the payload is not JSON')
        process.exit(2)
      }
    }
    const event = {
      v: ENVELOPE_VERSION,
      type,
      key: options.key ?? type,
      source: options.source ?? process.env.WORKSTATION_PUBSUB_SOURCE ?? 'cli',
      ts: Date.now(),
      id: randomUUID(),
      data
    }
    const socket = socketPath(options.socket)
    // the socket write is the whole contract: no reply, no retry
    const client = connect(socket, () => client.end(`${JSON.stringify(event)}\n`))
    client.on('error', (error: Error) => {
      console.error(`workstation-pubsub: ${socket}: ${error.message}`)
      process.exit(1)
    })
  })

program
  .command('watch')
  .description('attach to a running bus and print every event as it arrives')
  .option('--socket <path>', 'the bus socket')
  .option('--events <patterns>', 'comma-separated patterns; every event by default')
  .action((options: { socket?: string; events?: string }) => {
    const socket = socketPath(options.socket)
    const patterns = (options.events ?? '*')
      .split(',')
      .map((pattern) => pattern.trim())
      .filter((pattern) => pattern.length > 0)
    // the connection subscribes once, then reads the envelopes the bus writes
    const client = connect(socket, () => {
      client.write(`${JSON.stringify({ subscribe: patterns })}\n`)
      watchStream(client, process.stdout)
    })
    client.on('error', (error: Error) => {
      console.error(`workstation-pubsub: ${socket}: ${error.message}`)
      process.exit(1)
    })
    client.on('close', () => process.exit(0))
  })

program.parse()
