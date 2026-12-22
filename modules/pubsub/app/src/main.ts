#!/usr/bin/env node
// The bus's verbs: `run` (the unit), `publish` (one event, no reply), `watch`
// (attach and print), and the consumer wrappers `exec` and `stream`.
import { randomUUID } from 'node:crypto'
import { connect } from 'node:net'
import { join } from 'node:path'
import { Command } from 'commander'

import { Bus } from './bus.js'
import { count } from './options.js'
import { defaultSocket } from './socket.js'
import { ENVELOPE_VERSION } from './types.js'
import { runExec, runStream } from './subscribe.js'
import { watchStream } from './watch.js'

const stateHome = process.env.XDG_STATE_HOME ?? join(process.env.HOME ?? '/', '.local', 'state')

const socketPath = (option: string | undefined): string =>
  option ?? process.env.WORKSTATION_PUBSUB_SOCKET ?? defaultSocket('pubsub.sock')

// every refusal — no runtime dir to derive, a socket another instance holds, a
// path that is not a socket — reaches the top as a throw: one line on stderr
// and a non-zero exit, never a stack and never a half-started bus
process.on('uncaughtException', (error: Error) => {
  console.error(error.message)
  process.exit(1)
})

const program = new Command()
program.name('workstation-pubsub').description('the workstation pubsub bus')

program
  .command('run')
  .description('the bus: the publishers socket, the retained topics, the consumers')
  .option('--socket <path>', 'the publishers socket')
  .option('--state <dir>', 'the state directory')
  // the retention bounds carry no fallback: the unit declares them, so a
  // missing or unreadable count is a refusal, never a second default here
  .requiredOption('--history-days <n>', 'the persisted history window, in days', count)
  .requiredOption('--memory <n>', 'the in-memory history tail', count)
  .action((options: { socket?: string; state?: string; historyDays: number; memory: number }) => {
      const bus = new Bus({
        socket: socketPath(options.socket),
        stateDir: options.state ?? process.env.WORKSTATION_PUBSUB_STATE ?? join(stateHome, 'workstation', 'pubsub'),
        historyDays: options.historyDays,
        memoryLimit: options.memory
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

const patterns = (option: string | undefined): string[] =>
  (option ?? '*')
    .split(',')
    .map((pattern) => pattern.trim())
    .filter((pattern) => pattern.length > 0)

const command = (argv: string[]): string[] => argv.filter((argument) => argument !== '--')

program
  .command('exec')
  .description('subscribe and run one process per distinct event, concurrently')
  .option('--socket <path>', 'the bus socket')
  .option('--events <patterns>', 'comma-separated patterns; every event by default')
  .argument('[command...]', 'the handler, after --')
  .action((argv: string[], options: { socket?: string; events?: string }) => {
    runExec({ socket: socketPath(options.socket), patterns: patterns(options.events), command: command(argv) })
  })

program
  .command('stream')
  .description('subscribe and pipe every envelope to one long-lived process')
  .option('--socket <path>', 'the bus socket')
  .option('--events <patterns>', 'comma-separated patterns; every event by default')
  .argument('[command...]', 'the handler, after --')
  .action((argv: string[], options: { socket?: string; events?: string }) => {
    runStream({ socket: socketPath(options.socket), patterns: patterns(options.events), command: command(argv) })
  })

program.parse()
