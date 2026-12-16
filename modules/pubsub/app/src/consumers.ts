// The consumers: every consumer is an actor that takes the bus's event
// stream in its input, filters it by its own patterns and owns its work —
// stream keeps one child alive and restarts it, exec runs one process per
// event, in publication order.
import { spawn } from 'node:child_process'
import type { Observable } from 'rxjs'
import { filter, map } from 'rxjs'
import { assign, fromCallback, fromEventObservable, fromPromise, sendTo, setup } from 'xstate'

import { matchesAny } from './match.js'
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

export type Timing = {
  baseMs: number
  ceilingMs: number
  resetMs: number
}

type ConsumerEvent = { type: 'event'; event: Envelope }

// the consumer's own slice of the bus's stream, as events to its machine
const busEventsLogic = fromEventObservable<ConsumerEvent, { events: Observable<Envelope>; patterns: string[] }>(
  ({ input }) =>
    input.events.pipe(
      filter((event) => matchesAny(input.patterns, event.type)),
      map((event): ConsumerEvent => ({ type: 'event', event }))
    )
)

// the stream consumer's child: it receives the events to write and reports
// its exit
const childLogic = fromCallback<ConsumerEvent, { command: string[]; replay: Envelope[] }>(
  ({ sendBack, receive, input }) => {
    const [command, ...args] = input.command
    if (command === undefined) return
    const child = spawn(command, args, { stdio: ['pipe', 'inherit', 'inherit'] })
    child.on('error', () => {})
    // a handler that stops reading must not take the bus down
    child.stdin.on('error', () => {})
    child.on('close', () => sendBack({ type: 'exited' }))
    for (const event of input.replay) child.stdin.write(line(event))
    receive((event) => {
      if (child.stdin.writable) child.stdin.write(line(event.event))
    })

    return () => {
      child.kill('SIGTERM')
    }
  }
)

type StreamContext = {
  consumer: Consumer
  events: Observable<Envelope>
  replay: () => Envelope[]
  timing: Timing
  // the failures since the last long-lived child, and the delay they earned
  attempt: number
  delay: number
  startedAt: number
}

// running → backingOff → running: the child is invoked while running, the
// restart waits the delay the failure earned, and an event that arrives while
// the child is down is dropped
export const streamConsumerMachine = setup({
  types: {
    context: {} as StreamContext,
    input: {} as { consumer: Consumer; events: Observable<Envelope>; replay: () => Envelope[]; timing?: Partial<Timing> },
    events: {} as ConsumerEvent | { type: 'exited' } | { type: 'stop' }
  },
  actors: { events: busEventsLogic, child: childLogic },
  delays: { backoff: ({ context }) => context.delay },
  actions: {
    // a child that ran for a while starts over at the first delay
    countAttempt: assign(({ context }) => {
      const attempt = Date.now() - context.startedAt > context.timing.resetMs ? 0 : context.attempt

      return {
        attempt: attempt + 1,
        delay: Math.min(context.timing.ceilingMs, context.timing.baseMs * 2 ** attempt)
      }
    })
  }
}).createMachine({
  id: 'streamConsumer',
  initial: 'running',
  context: ({ input }) => ({
    consumer: input.consumer,
    events: input.events,
    replay: input.replay,
    timing: { baseMs: 1_000, ceilingMs: 30_000, resetMs: 10_000, ...input.timing },
    attempt: 0,
    delay: 0,
    startedAt: 0
  }),
  invoke: {
    id: 'events',
    src: 'events',
    input: ({ context }) => ({ events: context.events, patterns: context.consumer.events })
  },
  states: {
    running: {
      entry: assign({ startedAt: () => Date.now() }),
      invoke: {
        id: 'child',
        src: 'child',
        input: ({ context }) => ({ command: context.consumer.command, replay: context.replay() })
      },
      on: {
        event: { actions: sendTo('child', ({ event }) => event) },
        exited: { target: 'backingOff', actions: 'countAttempt' }
      }
    },
    backingOff: {
      after: { backoff: { target: 'running' } }
    },
    stopped: { type: 'final' }
  },
  on: {
    stop: { target: '.stopped' }
  }
})

const runLogic = fromPromise<void, { consumer: Consumer; event: Envelope }>(({ input }) =>
  runExec(input.consumer, input.event)
)

type ExecContext = {
  consumer: Consumer
  events: Observable<Envelope>
  queue: Envelope[]
  current: Envelope | null
}

// one process at a time, in publication order: the retained state first, then
// whatever the stream delivers while a run is in flight
export const execConsumerMachine = setup({
  types: {
    context: {} as ExecContext,
    input: {} as { consumer: Consumer; events: Observable<Envelope>; replay: () => Envelope[] },
    events: {} as ConsumerEvent | { type: 'stop' }
  },
  actors: { events: busEventsLogic, run: runLogic },
  guards: { queued: ({ context }) => context.queue.length > 0 },
  actions: {
    enqueue: assign({
      queue: ({ context, event }) => (event.type === 'event' ? [...context.queue, event.event] : context.queue)
    }),
    take: assign({
      current: ({ context }) => context.queue[0] ?? null,
      queue: ({ context }) => context.queue.slice(1)
    })
  }
}).createMachine({
  id: 'execConsumer',
  initial: 'next',
  context: ({ input }) => ({
    consumer: input.consumer,
    events: input.events,
    queue: input.replay(),
    current: null
  }),
  invoke: {
    id: 'events',
    src: 'events',
    input: ({ context }) => ({ events: context.events, patterns: context.consumer.events })
  },
  states: {
    next: {
      always: [
        { guard: 'queued', target: 'running', actions: 'take' },
        { target: 'idle' }
      ]
    },
    idle: {
      on: { event: { target: 'next', actions: 'enqueue' } }
    },
    running: {
      invoke: {
        id: 'run',
        src: 'run',
        input: ({ context }) => ({ consumer: context.consumer, event: context.current as Envelope }),
        onDone: { target: 'next' }
      },
      on: { event: { actions: 'enqueue' } }
    },
    stopped: { type: 'final' }
  },
  on: {
    stop: { target: '.stopped' }
  }
})
