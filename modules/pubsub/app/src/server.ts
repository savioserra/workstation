// The publishers' socket: one NDJSON line per event, nothing read back — and
// a subscriber connection, which sends its patterns once and then reads the
// matching envelopes. One subscription, one server: subscribing opens the
// socket, unsubscribing closes it.
import { createServer, type Socket } from 'node:net'
import { Observable } from 'rxjs'

import { claimSocket, held } from './socket.js'
import type { Published } from './types.js'

export type Incoming =
  | { kind: 'publish'; published: Published }
  | { kind: 'subscribe'; socket: Socket; patterns: string[] }

const parsePublished = (value: unknown): Published | null => {
  if (typeof value !== 'object' || value === null) return null
  const candidate = value as Partial<Published>
  if (typeof candidate.type !== 'string' || candidate.type.length === 0) return null

  return candidate as Published
}

const parseSubscribe = (value: unknown): string[] | null => {
  if (typeof value !== 'object' || value === null) return null
  const patterns = (value as { subscribe?: unknown }).subscribe
  if (!Array.isArray(patterns)) return null
  const list = patterns.filter((pattern): pattern is string => typeof pattern === 'string' && pattern.length > 0)

  return list.length > 0 ? list : null
}

export const listen = (path: string): Observable<Incoming> =>
  new Observable<Incoming>((subscriber) => {
    const server = createServer((socket: Socket) => {
      let buffer = ''
      let subscribed = false
      socket.setEncoding('utf8')
      socket.on('error', () => {})
      socket.on('data', (chunk: string) => {
        buffer += chunk
        for (let index = buffer.indexOf('\n'); index >= 0; index = buffer.indexOf('\n')) {
          const line = buffer.slice(0, index)
          buffer = buffer.slice(index + 1)
          let value: unknown
          try {
            value = JSON.parse(line)
          } catch {
            continue
          }
          // a connection subscribes once; every other line is an event
          if (!subscribed) {
            const patterns = parseSubscribe(value)
            if (patterns !== null) {
              subscribed = true
              subscriber.next({ kind: 'subscribe', socket, patterns })
              continue
            }
          }
          const published = parsePublished(value)
          if (published) subscriber.next({ kind: 'publish', published })
        }
      })
    })

    // a bind that loses the race to another instance is a refusal too: the
    // path stays as it is, the claim's probe is never repeated
    server.on('error', (error: NodeJS.ErrnoException) =>
      subscriber.error(error.code === 'EADDRINUSE' ? held(path) : error)
    )

    // the claim decides whether there is a path to bind at all
    let closed = false
    claimSocket(path).then(
      () => {
        if (!closed) server.listen(path)
      },
      (error: Error) => subscriber.error(error)
    )

    return () => {
      closed = true
      server.close()
    }
  })
