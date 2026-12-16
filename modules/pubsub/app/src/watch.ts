// The watch consumer: every event the bus retains or publishes, one line each.
import { createInterface } from 'node:readline'

import type { Envelope } from './types.js'

const pad = (value: number, width: number): string => String(value).padStart(width, '0')

// 21:29:04.412  agent.state  %0  tmux  {"pane":"%0"}
export const formatEvent = (event: Envelope): string => {
  const at = new Date(event.ts)
  const time = `${pad(at.getHours(), 2)}:${pad(at.getMinutes(), 2)}:${pad(at.getSeconds(), 2)}.${pad(at.getMilliseconds(), 3)}`
  const data = event.data === null || event.data === undefined ? '' : `  ${JSON.stringify(event.data)}`

  return `${time}  ${event.type}  ${event.key}  ${event.source}${data}`
}

// one NDJSON envelope per line on stdin, one formatted line per envelope
export const watchStream = (input: NodeJS.ReadableStream, output: NodeJS.WritableStream): void => {
  const lines = createInterface({ input })
  lines.on('line', (line) => {
    try {
      const event = JSON.parse(line) as Envelope
      if (typeof event.type === 'string' && typeof event.id === 'string') output.write(`${formatEvent(event)}\n`)
    } catch {
      // a line that is not an envelope
    }
  })
}
