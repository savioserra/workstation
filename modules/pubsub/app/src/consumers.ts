// The consumers: exec runs once per event, stream stays up and is restarted.
import { spawn, type ChildProcess } from 'node:child_process'

import type { Consumer, Envelope } from './types.js'

const line = (event: Envelope): string => `${JSON.stringify(event)}\n`

// one process per event, the envelope on stdin; the exit status is not read
export const runExec = (consumer: Consumer, event: Envelope): Promise<void> =>
  new Promise((resolve) => {
    const [command, ...args] = consumer.command
    if (command === undefined) {
      resolve()

      return
    }
    const child = spawn(command, args, { stdio: ['pipe', 'inherit', 'inherit'] })
    child.on('error', () => resolve())
    child.on('close', () => resolve())
    // a handler that exits without reading must not take the bus down
    child.stdin.on('error', () => {})
    child.stdin.end(line(event))
  })

const RESTART_CEILING_MS = 30_000
const RESTART_RESET_MS = 10_000

export class StreamConsumer {
  private child: ChildProcess | null = null
  private timer: NodeJS.Timeout | null = null
  private attempt = 0
  private stopped = false

  constructor(
    private readonly consumer: Consumer,
    private readonly replay: () => Envelope[]
  ) {}

  start(): void {
    this.spawnChild()
  }

  send(event: Envelope): void {
    const stdin = this.child?.stdin
    if (stdin && stdin.writable) stdin.write(line(event))
  }
  stop(): void {
    this.stopped = true
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
    this.child?.kill('SIGTERM')
    this.child = null
  }

  private spawnChild(): void {
    if (this.stopped) return
    const [command, ...args] = this.consumer.command
    if (command === undefined) return

    const child = spawn(command, args, { stdio: ['pipe', 'inherit', 'inherit'] })
    this.child = child
    const started = Date.now()
    child.on('error', () => {})
    // a handler that stops reading must not take the bus down
    child.stdin.on('error', () => {})
    child.on('close', () => {
      if (this.child !== child) return
      this.child = null
      // a child that ran for a while starts over at the first delay
      if (Date.now() - started > RESTART_RESET_MS) this.attempt = 0
      this.scheduleRestart()
    })
    for (const event of this.replay()) this.send(event)
  }

  private scheduleRestart(): void {
    if (this.stopped) return
    const delay = Math.min(RESTART_CEILING_MS, 1000 * 2 ** this.attempt)
    this.attempt += 1
    this.timer = setTimeout(() => this.spawnChild(), delay)
  }
}
