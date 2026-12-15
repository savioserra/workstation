// The bus: publishers in, topics retained, consumers out.
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { Subject, Subscription, concatMap, filter, from, interval } from 'rxjs'

import { StreamConsumer, runExec } from './consumers.js'
import { matchesAny } from './match.js'
import { listen } from './server.js'
import { EventStore } from './store.js'
import { ENVELOPE_VERSION, type Consumer, type Envelope, type Published } from './types.js'

const PRUNE_MS = 15 * 60_000
const SEEN_LIMIT = 512

export type BusOptions = {
  socket: string
  stateDir: string
  manifest: string
  historyDays: number
  memoryLimit: number
}

const readManifest = (path: string): Consumer[] => {
  if (path.length === 0) return []
  let parsed: unknown
  try {
    parsed = JSON.parse(readFileSync(path, 'utf8'))
  } catch {
    return []
  }
  if (!Array.isArray(parsed)) return []

  return parsed.filter((entry): entry is Consumer => {
    const candidate = entry as Partial<Consumer>

    return (
      typeof candidate.name === 'string' &&
      Array.isArray(candidate.events) &&
      (candidate.kind === 'exec' || candidate.kind === 'stream') &&
      Array.isArray(candidate.command)
    )
  })
}

export class Bus {
  private readonly events = new Subject<Envelope>()
  private readonly subscriptions = new Subscription()
  private readonly streams: StreamConsumer[] = []
  private readonly seen = new Set<string>()
  private readonly store: EventStore
  private readonly consumers: Consumer[]
  private server: ReturnType<typeof listen> | null = null

  constructor(private readonly options: BusOptions) {
    this.store = new EventStore({
      dir: options.stateDir,
      historyDays: options.historyDays,
      memoryLimit: options.memoryLimit
    })
    this.consumers = readManifest(options.manifest)
  }

  start(): void {
    this.server = listen(this.options.socket, (published) => this.publish(published))

    for (const consumer of this.consumers) {
      const wanted = filter<Envelope>((event) => matchesAny(consumer.events, event.type))
      if (consumer.kind === 'stream') {
        const stream = new StreamConsumer(consumer, () => this.store.retained(consumer.events))
        this.streams.push(stream)
        stream.start()
        this.subscriptions.add(this.events.pipe(wanted).subscribe((event) => stream.send(event)))
        continue
      }
      // one event at a time per consumer, in publication order
      this.subscriptions.add(
        this.events.pipe(wanted, concatMap((event) => from(runExec(consumer, event)))).subscribe()
      )
      // a consumer that starts late still sees the current state
      for (const event of this.store.retained(consumer.events)) {
        this.subscriptions.add(from(runExec(consumer, event)).subscribe())
      }
    }

    this.subscriptions.add(interval(PRUNE_MS).subscribe(() => this.store.prune()))
  }

  publish(published: Published): void {
    const id = published.id ?? randomUUID()
    if (this.seen.has(id)) return
    this.seen.add(id)
    if (this.seen.size > SEEN_LIMIT) {
      const oldest = this.seen.values().next().value
      if (oldest !== undefined) this.seen.delete(oldest)
    }

    const event: Envelope = {
      v: ENVELOPE_VERSION,
      type: published.type,
      key: published.key ?? published.type,
      source: published.source ?? 'unknown',
      ts: published.ts ?? Date.now(),
      id,
      data: published.data ?? null
    }
    this.store.append(event)
    this.events.next(event)
  }

  stop(): void {
    this.subscriptions.unsubscribe()
    for (const stream of this.streams) stream.stop()
    this.server?.close()
    this.events.complete()
  }
}
