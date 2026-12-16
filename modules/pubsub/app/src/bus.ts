// The bus: publishers in, topics retained, subscribers out. The lifecycle is
// a machine; the fan-out is the socket — a consumer attaches and subscribes,
// the bus never spawns one.
import { randomUUID } from 'node:crypto'
import type { Socket } from 'node:net'
import { interval, map } from 'rxjs'
import { assign, createActor, fromEventObservable, setup, type ActorRefFrom } from 'xstate'

import { matchesAny } from './match.js'
import { listen } from './server.js'
import { EventStore } from './store.js'
import { ENVELOPE_VERSION, type Envelope, type Published } from './types.js'

const PRUNE_MS = 15 * 60_000
const SEEN_LIMIT = 512

export type BusOptions = {
  socket: string
  stateDir: string
  historyDays: number
  memoryLimit: number
}

type BusEvent =
  | { type: 'start' }
  | { type: 'stop' }
  | { type: 'published'; published: Published }
  | { type: 'subscribed'; socket: Socket; patterns: string[] }
  | { type: 'prune' }

type Subscriber = { socket: Socket; patterns: string[] }

type BusContext = {
  options: BusOptions
  store: EventStore
  subscribers: Subscriber[]
  seen: Set<string>
}

const writeTo = (socket: Socket, event: Envelope): void => {
  if (socket.writable) socket.write(`${JSON.stringify(event)}\n`)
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
      for (const subscriber of context.subscribers) {
        if (matchesAny(subscriber.patterns, envelope.type)) writeTo(subscriber.socket, envelope)
      }
    },
    prune: ({ context }) => {
      context.store.prune()
    },
    closeSubscribers: ({ context }) => {
      for (const subscriber of context.subscribers) subscriber.socket.destroy()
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
    subscribers: [],
    seen: new Set<string>()
  }),
  states: {
    stopped: {
      on: { start: { target: 'running' } }
    },
    running: {
      exit: 'closeSubscribers',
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

// the unit's handle: start and stop
export class Bus {
  private readonly actor: ActorRefFrom<typeof busMachine>

  constructor(options: BusOptions) {
    this.actor = createActor(busMachine, { input: options })
    this.actor.start()
  }

  start(): void {
    this.actor.send({ type: 'start' })
  }

  stop(): void {
    this.actor.send({ type: 'stop' })
  }
}
