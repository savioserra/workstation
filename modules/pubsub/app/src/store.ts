// The event log: one NDJSON file, the retained value per type, and a bounded
// in-memory ring.
import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

import { matchesAny } from './match.js'
import { ENVELOPE_VERSION, type Envelope } from './types.js'

const DAY_MS = 86_400_000

export type StoreOptions = {
  dir: string
  historyDays: number
  memoryLimit: number
}

export const parseEvent = (line: string): Envelope | null => {
  try {
    const value = JSON.parse(line) as Partial<Envelope>
    if (typeof value.type !== 'string' || typeof value.ts !== 'number' || typeof value.id !== 'string') return null

    return {
      v: typeof value.v === 'number' ? value.v : ENVELOPE_VERSION,
      type: value.type,
      key: typeof value.key === 'string' ? value.key : value.type,
      source: typeof value.source === 'string' ? value.source : 'unknown',
      ts: value.ts,
      id: value.id,
      data: value.data ?? null
    }
  } catch {
    return null
  }
}

export class EventStore {
  private readonly file: string
  private readonly ring: Envelope[] = []
  private readonly last = new Map<string, Envelope>()

  constructor(private readonly options: StoreOptions) {
    mkdirSync(options.dir, { recursive: true })
    this.file = join(options.dir, 'events.ndjson')
    this.load()
  }

  private load(): void {
    if (!existsSync(this.file)) return
    const cutoff = Date.now() - this.options.historyDays * DAY_MS
    for (const line of readFileSync(this.file, 'utf8').split('\n')) {
      if (line.length === 0) continue
      const event = parseEvent(line)
      if (event && event.ts >= cutoff) this.remember(event)
    }
  }

  private remember(event: Envelope): void {
    this.last.set(`${event.type}\u0000${event.key}`, event)
    this.ring.push(event)
    if (this.ring.length > this.options.memoryLimit) this.ring.shift()
  }

  append(event: Envelope): void {
    this.remember(event)
    appendFileSync(this.file, `${JSON.stringify(event)}\n`)
  }

  // the last event of every type and key the patterns subscribe to
  retained(patterns: readonly string[]): Envelope[] {
    return [...this.last.values()].filter((event) => matchesAny(patterns, event.type))
  }

  history(): readonly Envelope[] {
    return this.ring
  }

  // the file keeps its history window, the ring its bounded tail
  prune(now: number = Date.now()): void {
    const cutoff = now - this.options.historyDays * DAY_MS
    while (this.ring.length > 0 && this.ring[0]!.ts < cutoff) this.ring.shift()
    if (!existsSync(this.file)) return

    const kept = readFileSync(this.file, 'utf8')
      .split('\n')
      .filter((line) => line.length > 0)
      .map(parseEvent)
      .filter((event): event is Envelope => event !== null && event.ts >= cutoff)
    const tmp = `${this.file}.tmp`
    writeFileSync(tmp, `${kept.map((event) => JSON.stringify(event)).join('\n')}${kept.length > 0 ? '\n' : ''}`)
    renameSync(tmp, this.file)
  }
}
