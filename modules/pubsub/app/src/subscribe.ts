// The consumer wrappers: a subscriber connection feeding a command — exec
// spawns one process per distinct event without waiting for earlier handlers;
// stream keeps one process and pipes every distinct envelope to it. Neither
// owns the bus: they attach, and the unit that runs them restarts them.
import { spawn } from 'node:child_process'
import { connect } from 'node:net'
import { createInterface } from 'node:readline'
import { isDeepStrictEqual } from 'node:util'
import { Subject, distinctUntilChanged } from 'rxjs'

export type Wrapper = {
  socket: string
  patterns: string[]
  command: string[]
  // the bus went away, or the handler did: the unit restarts the wrapper
  onClose?: () => void
}

// a consumer acts on each consecutive change of type, key, source and data;
// the envelope's id and timestamp make every line unique, so they are not part
// of what makes an event distinct
const sameEvent = (a: string, b: string): boolean => {
  try {
    const left = JSON.parse(a) as Record<string, unknown>
    const right = JSON.parse(b) as Record<string, unknown>
    const fields = (event: Record<string, unknown>) => ({
      type: event.type,
      key: event.key,
      source: event.source,
      data: event.data
    })

    return isDeepStrictEqual(fields(left), fields(right))
  } catch {
    return a === b
  }
}

const subscribe = (socket: string, patterns: string[], onLine: (line: string) => void, onClose: () => void): void => {
  const client = connect(socket, () => {
    client.write(`${JSON.stringify({ subscribe: patterns })}\n`)
  })
  const lines = new Subject<string>()
  lines.pipe(distinctUntilChanged(sameEvent)).subscribe(onLine)
  client.setEncoding('utf8')
  createInterface({ input: client }).on('line', (line) => lines.next(line))
  // a bus that is not there, or went away: the unit restarts the wrapper
  client.on('error', () => {})
  client.on('close', () => {
    lines.complete()
    onClose()
  })
}

// one process per distinct event, its envelope on stdin; an event never waits
// for an earlier handler and the exit status is not read
export const runExec = ({ socket, patterns, command, onClose = () => process.exit(0) }: Wrapper): void => {
  const [program, ...args] = command
  if (program === undefined) return
  subscribe(
    socket,
    patterns,
    (line) => {
      const child = spawn(program, args, { stdio: ['pipe', 'inherit', 'inherit'] })
      child.on('error', () => {})
      // a handler that exits without reading must not take the wrapper down
      child.stdin.on('error', () => {})
      child.stdin.end(`${line}\n`)
    },
    onClose
  )
}

// one long-lived process, every distinct envelope on its stdin; the child going
// away ends the wrapper, and a bus that goes away takes the child with it
export const runStream = ({ socket, patterns, command, onClose = () => process.exit(0) }: Wrapper): void => {
  const [program, ...args] = command
  if (program === undefined) return
  const child = spawn(program, args, { stdio: ['pipe', 'inherit', 'inherit'] })
  child.stdin.on('error', () => {})
  child.on('error', onClose)
  child.on('close', onClose)
  subscribe(
    socket,
    patterns,
    (line) => {
      if (child.stdin.writable) child.stdin.write(`${line}\n`)
    },
    () => {
      child.kill('SIGTERM')
      onClose()
    }
  )
}
