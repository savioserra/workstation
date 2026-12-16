// The bus: publishers in, topics retained, consumers out. The lifecycle is a
// machine — the socket, the prune clock and the consumers' actors belong to
// the running state — and the fan-out is a stream.
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import type { Socket } from 'node:net'
import { Subject, interval, map } from 'rxjs'
import { assign, createActor, fromEventObservable, setup, type ActorRefFrom } from 'xstate'

import { execConsumerMachine, streamConsumerMachine } from './consumers.js'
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

type BusEvent =
  | { type: 'start' }
  | { type: 'stop' }
  | { type: 'published'; published: Published }
  | { type: 'subscribed'; socket: Socket; patterns: string[] }
  | { type: 'prune' }

type Subscriber = { socket: Socket; patterns: string[] }

const writeTo = (socket: Socket, event: Envelope): void => {
  if (socket.writable) socket.write(`${JSON.stringify(event)}\n`)
}

type BusContext = {
  options: BusOptions
  store: EventStore
  consumers: Consumer[]
  // the fan-out: every consumer actor subscribes to this itself
  events: Subject<Envelope>
  // one actor per consumer; the bus only ever tells them to stop
  consumersRefs: { send: (event: { type: 'stop' }) => void }[]
  // the connections that subscribed to the stream, `watch` among them
  subscribers: Subscriber[]
  seen: Set<string>
}

// the publishers' socket, and the prune clock, as event streams
const socketLogic = fromEventObservable<BusEvent, { socket: string }>(({ input }) =>
  listen(input.socket).pipe(
    map((incoming): BusEvent =>
      incoming.kind === 'subscribe'
        ? { type: 'subscribed', socket: incoming.socket, patterns: incoming.patterns }
        : { type: 'published', published: incoming.published }
    )
  )
)

const pruneLogic = fromEventObservable<BusEvent, { ms: number }>(({ input }) =>
  interval(input.ms).pipe(map((): BusEvent => ({ type: 'prune' })))
)

export const busMachine = setup({
  types: {
    context: {} as BusContext,
    input: {} as BusOptions,
    events: {} as BusEvent
  },
  actors: { socket: socketLogic, prune: pruneLogic },
  actions: {
    // one actor per consumer; each takes the stream and its own patterns
    wire: assign(({ context, spawn }) => ({
      consumersRefs: context.consumers.map((consumer) =>
        spawn(consumer.kind === 'stream' ? streamConsumerMachine : execConsumerMachine, {
          input: { consumer, events: context.events, replay: () => context.store.retained(consumer.events) }
        })
      )
    })),
    unwire: ({ context }) => {
      // a spawned actor is stopped through its own final state
      for (const ref of context.consumersRefs) ref.send({ type: 'stop' })
      for (const subscriber of context.subscribers) subscriber.socket.destroy()
      context.events.complete()
    },
    // a subscriber that attaches late still sees the current state
    subscribed: assign(({ context, event }) => {
      if (event.type !== 'subscribed') return {}
      for (const kept of context.store.retained(event.patterns)) writeTo(event.socket, kept)

      return { subscribers: [...context.subscribers, { socket: event.socket, patterns: event.patterns }] }
    }),
    publish: ({ context, event }) => {
      if (event.type !== 'published') return
      const published = event.published
      const id = published.id ?? randomUUID()
      if (context.seen.has(id)) return
      context.seen.add(id)
      if (context.seen.size > SEEN_LIMIT) {
        const oldest = context.seen.values().next().value
        if (oldest !== undefined) context.seen.delete(oldest)
      }

      const envelope: Envelope = {
        v: ENVELOPE_VERSION,
        type: published.type,
        key: published.key ?? published.type,
        source: published.source ?? 'unknown',
        ts: published.ts ?? Date.now(),
        id,
        data: published.data ?? null
      }
      context.store.append(envelope)
      context.events.next(envelope)
      for (const subscriber of context.subscribers) {
        if (matchesAny(subscriber.patterns, envelope.type)) writeTo(subscriber.socket, envelope)
      }
    },
    prune: ({ context }) => {
      context.store.prune()
    }
  }
}).createMachine({
  id: 'bus',
  initial: 'stopped',
  context: ({ input }) => ({
    options: input,
    store: new EventStore({
      dir: input.stateDir,
      historyDays: input.historyDays,
      memoryLimit: input.memoryLimit
    }),
    consumers: readManifest(input.manifest),
    events: new Subject<Envelope>(),
    consumersRefs: [],
    subscribers: [],
    seen: new Set<string>()
  }),
  states: {
    stopped: {
      on: { start: { target: 'running' } }
    },
    running: {
      entry: 'wire',
      exit: 'unwire',
      invoke: [
        { id: 'socket', src: 'socket', input: ({ context }) => ({ socket: context.options.socket }) },
        { id: 'prune', src: 'prune', input: () => ({ ms: PRUNE_MS }) }
      ],
      on: {
        published: {
          actions: [
            'publish',
            // a connection that went away leaves the list
            assign({ subscribers: ({ context }) => context.subscribers.filter((entry) => entry.socket.writable) })
          ]
        },
        subscribed: { actions: 'subscribed' },
        prune: { actions: 'prune' },
        stop: { target: 'stopped' }
      }
    }
  }
})

// the unit's handle: start, publish, stop
export class Bus {
  private readonly actor: ActorRefFrom<typeof busMachine>

  constructor(options: BusOptions) {
    this.actor = createActor(busMachine, { input: options })
    this.actor.start()
  }

  start(): void {
    this.actor.send({ type: 'start' })
  }

  publish(published: Published): void {
    this.actor.send({ type: 'published', published })
  }

  stop(): void {
    this.actor.send({ type: 'stop' })
  }
}
