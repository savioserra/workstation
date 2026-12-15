// The bus publisher: one NDJSON envelope per line on the bus socket, no
// reply. A dropped connection costs the events written while it was down; the
// owner re-publishes its state on the next connect.
import { randomUUID } from 'node:crypto'
import { connect, type Socket } from 'node:net'

export type Published = { type: string; key: string; data: unknown }

export class Publisher {
  private socket: Socket | null = null
  private connecting = false

  constructor(
    private readonly path: string,
    private readonly source: string,
    private readonly resync: () => Published[] = () => []
  ) {}

  publish(event: Published): void {
    const line = `${JSON.stringify({
      v: 1,
      type: event.type,
      key: event.key,
      source: this.source,
      ts: Date.now(),
      id: randomUUID(),
      data: event.data
    })}\n`

    const socket = this.socket
    if (socket !== null && socket.writable) {
      socket.write(line)

      return
    }
    this.connect(line)
  }

  stop(): void {
    this.socket?.destroy()
    this.socket = null
  }

  private connect(line: string): void {
    if (this.connecting) return
    this.connecting = true
    const socket = connect(this.path, () => {
      this.connecting = false
      this.socket = socket
      socket.write(line)
      for (const event of this.resync()) this.publish(event)
    })
    socket.on('error', () => {
      this.connecting = false
      this.socket = null
    })
    socket.on('close', () => {
      this.socket = null
    })
  }
}
