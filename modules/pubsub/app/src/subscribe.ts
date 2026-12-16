// The consumer wrappers: a subscriber connection feeding a command — exec runs
// one process per event, in publication order; stream keeps one process and
// pipes every envelope to it. Neither owns the bus: they attach, and the unit
// that runs them restarts them.
import { spawn } from 'node:child_process'
import { connect } from 'node:net'
import { createInterface } from 'node:readline'

export type Wrapper = {
  socket: string
  patterns: string[]
  command: string[]
  // the bus went away, or the handler did: the unit restarts the wrapper
  onClose?: () => void
}

const subscribe = (socket: string, patterns: string[], onLine: (line: string) => void, onClose: () => void): void => {
  const client = connect(socket, () => {
    client.write(`${JSON.stringify({ subscribe: patterns })}\n`)
  })
  client.setEncoding('utf8')
  createInterface({ input: client }).on('line', onLine)
  // a bus that is not there, or went away: the unit restarts the wrapper
  client.on('error', () => {})
  client.on('close', onClose)
}

// one process per event, the envelope on stdin, the next event after it
// closes; the exit status is not read
export const runExec = ({ socket, patterns, command, onClose = () => process.exit(0) }: Wrapper): void => {
  const [program, ...args] = command
  if (program === undefined) return
  let chain: Promise<void> = Promise.resolve()
  subscribe(
    socket,
    patterns,
    (line) => {
      chain = chain.then(
        () =>
          new Promise<void>((resolve) => {
            const child = spawn(program, args, { stdio: ['pipe', 'inherit', 'inherit'] })
            child.on('error', () => resolve())
            child.on('close', () => resolve())
            // a handler that exits without reading must not take the wrapper down
            child.stdin.on('error', () => {})
            child.stdin.end(`${line}\n`)
          })
      )
    },
    onClose
  )
}

// one long-lived process, every envelope on its stdin; the child going away
// ends the wrapper, and a bus that goes away takes the child with it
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
