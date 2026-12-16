// The publishers' socket: one NDJSON line per event, nothing read back.
// One subscription, one server: subscribing opens the socket, unsubscribing
// closes it.
import { existsSync, mkdirSync, unlinkSync } from 'node:fs'
import { createServer, type Socket } from 'node:net'
import { dirname } from 'node:path'
import { Observable } from 'rxjs'

import type { Published } from './types.js'

const parse = (line: string): Published | null => {
  try {
    const value = JSON.parse(line) as Partial<Published>
    if (typeof value.type !== 'string' || value.type.length === 0) return null

    return value as Published
  } catch {
    return null
  }
}

export const listen = (path: string): Observable<Published> =>
  new Observable<Published>((subscriber) => {
    mkdirSync(dirname(path), { recursive: true })
    if (existsSync(path)) unlinkSync(path)

    const server = createServer((socket: Socket) => {
      let buffer = ''
      socket.setEncoding('utf8')
      socket.on('error', () => {})
      socket.on('data', (chunk: string) => {
        buffer += chunk
        for (let index = buffer.indexOf('\n'); index >= 0; index = buffer.indexOf('\n')) {
          const published = parse(buffer.slice(0, index))
          buffer = buffer.slice(index + 1)
          if (published) subscriber.next(published)
        }
      })
    })
    server.listen(path)

    return () => {
      server.close()
    }
  })
