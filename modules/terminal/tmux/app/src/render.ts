#!/usr/bin/env node
// The tmux consumer: the pane border, the client status and the notifications,
// from what the adapter publishes.
// | Event | Renders |
// | --- | --- |
// | `agent.state`, `pane.state` | the pane's `@workstation-agent` line, the notification on a transition |
// | `client.state` | the focused pane's report and progress on that client's terminal |
// | `tmux.server` | the live sets (what left is pruned), the global `@workstation-host` |
import { execFileSync } from 'node:child_process'
import { appendFileSync, closeSync, openSync, writeSync } from 'node:fs'
import { createInterface } from 'node:readline'
import { hostname, userInfo } from 'node:os'
import { Subject, auditTime, distinctUntilChanged, groupBy, map, mergeMap } from 'rxjs'

import { reportBody } from './records.js'
import type { AgentState, ClientState, PaneState, ServerState, Wanted } from './types.js'

// WORKSTATION_TMUX_RENDER_LOG=<file> traces what the consumer received and wrote
const debugLog = process.env.WORKSTATION_TMUX_RENDER_LOG
const debug = (line: string): void => {
  if (debugLog === undefined) return
  try {
    appendFileSync(debugLog, `${Date.now()} ${line}\n`)
  } catch {
    // a log that cannot be written is not the consumer's problem
  }
}

const SETTLE_MS = 150
const GAP = '\u2500'.repeat(4)
const HOST_GLYPH = '\uEB01'
const BUTTONS = 9
const COLOURS: Record<string, string> = {
  working: 'colour214',
  blocked: 'colour39',
  done: 'colour78',
  error: 'colour203',
  idle: 'colour245'
}

type Envelope = { type: string; key: string; data: unknown }

type Args = { positional: string[]; flags: Map<string, string> }

const parseArgs = (argv: string[]): Args => {
  const positional: string[] = []
  const flags = new Map<string, string>()
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index]!
    if (!arg.startsWith('--')) {
      positional.push(arg)
      continue
    }
    const value = argv[index + 1]
    if (value !== undefined && !value.startsWith('--')) {
      flags.set(arg, value)
      index += 1
    } else {
      flags.set(arg, '')
    }
  }

  return { positional, flags }
}

const { flags } = parseArgs(process.argv.slice(2))
const tmuxPath = flags.get('--tmux') ?? process.env.WORKSTATION_TMUX_SOCKET ?? ''
const notifyEnabled = (flags.get('--notify') ?? '1') === '1'

const agents = new Map<string, AgentState>()
const panes = new Map<string, PaneState>()
const clients = new Map<string, ClientState>()
const notified = new Map<string, string>()
let server: ServerState | null = null

// the machine's canonical name comes from the adapter's server event
const hostSegment = (): string => `[${HOST_GLYPH} ${userInfo().username}@${server?.host ?? hostname().split('.')[0] ?? ''}]`

const tmux = (args: string[]): void => {
  const full = tmuxPath.length > 0 ? ['-S', tmuxPath, ...args] : args
  try {
    execFileSync('tmux', full, { stdio: ['ignore', 'ignore', 'ignore'] })
  } catch {
    // a pane or client that left is not an error
  }
}

const writeTty = (tty: string, text: string): void => {
  try {
    const fd = openSync(tty, 'w')
    writeSync(fd, text)
    closeSync(fd)
  } catch {
    // a terminal that went away
  }
}

// the terminal title the ui-tui writes: `<marker> <session name> · <model>
// · <cwd>`, name and cwd omitted when empty, a plain brand string when no
// model is known
const parseTitle = (title: string, session: string): { topic: string; model: string } => {
  let rest = title
  let marked = false
  const space = title.indexOf(' ')
  if (space > 0) {
    const first = title.slice(0, space)
    if (/[^A-Za-z0-9_./~+-]/.test(first)) {
      rest = title.slice(space + 1)
      marked = true
    }
  }

  let topic = ''
  let model = ''
  if (rest.includes(' · ')) {
    const segments = rest.split(' · ')
    const last = segments[segments.length - 1] ?? ''
    const head = segments.slice(0, -1)
    const cwd = /^[~/.…]/.test(last) || last.includes('/')
    if (cwd) {
      model = head[head.length - 1] ?? ''
      topic = head.length > 1 ? (head[0] ?? '') : ''
    } else {
      model = last
      topic = head[0] ?? ''
    }
  } else if (marked) {
    model = rest
  } else if (rest.includes(' ')) {
    topic = rest
  }
  if (topic.length === 0 || topic === session) topic = session

  return { topic, model: model.toLowerCase() }
}

const escape = (value: string): string => value.replace(/#/g, '##')

const buildLine = (pane: string): string | null => {
  const agent = agents.get(pane)
  const wanted = agent?.wanted ?? null
  if (wanted === null) return null
  const state = panes.get(pane)
  const { topic, model } = parseTitle(state?.title ?? '', state?.session ?? '')
  const colour = COLOURS[wanted.state] ?? 'colour245'

  let head = `[#[fg=${colour}]${wanted.state}#[default]`
  if (model.length > 0) head = `${head}@${escape(model)}`
  head = `${head}]${GAP}`

  // the line's own width: the bracket, the gap, the border's right side
  const room = (state?.width ?? 0) - head.length - hostSegment().length - BUTTONS
  const glyphs = [...topic]
  let text = escape(topic)
  if (glyphs.length > room) {
    text = room > 1 ? `${glyphs.slice(0, room - 1).join('')}…` : ''
  }

  return `${head}${text}`
}

const clientReport = (tty: string): { token: string; body: string; progress: string } => {
  const client = clients.get(tty)
  if (client === undefined) return { token: `${tty}|gone`, body: '', progress: '' }
  const wanted = agents.get(client.pane)?.wanted ?? null
  const body = wanted === null ? 'state=clear' : reportBody(wanted)
  const progress =
    wanted !== null && wanted.state === 'working' ? (wanted.progress !== null ? `1;${wanted.progress}` : '3') : '0'

  return { token: `${tty}|${client.pane}|${body}|${progress}`, body, progress }
}

const emitClient = (tty: string): void => {
  const { body, progress } = clientReport(tty)
  if (body.length === 0) return
  writeTty(tty, `\u001b]7501;${body}\u001b\\`)
  writeTty(tty, `\u001b]9;4;${progress}\u001b\\`)
}

const decode = (msg: string | null): string => {
  if (msg === null) return ''
  try {
    return Buffer.from(msg, 'base64').toString('utf8').replace(/[\u0000-\u001f\u007f]/g, ' ').slice(0, 120)
  } catch {
    return ''
  }
}

const notify = (pane: string): void => {
  const wanted: Wanted | null = agents.get(pane)?.wanted ?? null
  if (wanted === null || !['blocked', 'error', 'done'].includes(wanted.state)) {
    notified.delete(pane)

    return
  }
  const token = `${wanted.state}|${wanted.kind ?? ''}|${wanted.id}|${wanted.msg ?? ''}`
  if (notified.get(pane) === token) return
  notified.set(pane, token)
  if (!notifyEnabled) return

  const state = panes.get(pane)
  const session = state?.session ?? ''
  const parts = [`${wanted.app ?? 'tmux'}: ${wanted.state}`]
  if (wanted.kind !== null) parts.push(`(${wanted.kind})`)
  const message = decode(wanted.msg)
  if (message.length > 0) parts.push(`- ${message}`)
  parts.push(`[${session}:${state?.index ?? ''}]`)
  const text = parts.join(' ')

  for (const client of clients.values()) {
    if (client.control || client.session !== session || client.pane === pane) continue
    debug(`notify ${pane} -> ${client.tty} ${text}`)
    writeTty(client.tty, `\u001b]9;${text}\u001b\\`)
  }
}

const paneRenders = new Subject<string>()
const clientRenders = new Subject<string>()

paneRenders
  .pipe(
    groupBy((pane) => pane),
    mergeMap((group) =>
      group.pipe(
        auditTime(SETTLE_MS),
        map((pane) => [pane, buildLine(pane)] as const),
        distinctUntilChanged((a, b) => a[1] === b[1])
      )
    )
  )
  .subscribe(([pane, line]) => {
    debug(`pane ${pane} -> ${line ?? 'unset'}`)
    if (line === null) tmux(['set-option', '-p', '-u', '-t', pane, '@workstation-agent'])
    else tmux(['set-option', '-p', '-t', pane, '@workstation-agent', line])
  })

clientRenders
  .pipe(
    groupBy((tty) => tty),
    mergeMap((group) =>
      group.pipe(
        auditTime(SETTLE_MS),
        map((tty) => [tty, clientReport(tty).token] as const),
        distinctUntilChanged((a, b) => a[1] === b[1])
      )
    )
  )
  .subscribe(([tty]) => {
    debug(`client ${tty} -> ${clientReport(tty).token}`)
    emitClient(tty)
  })

const handle = (event: Envelope): void => {
  debug(`event ${event.type} ${event.key}`)
  if (event.type === 'agent.state') {
    agents.set(event.key, event.data as AgentState)
    paneRenders.next(event.key)
    notify(event.key)
    // every client focused on this pane shows its report
    for (const client of clients.values()) if (client.pane === event.key) clientRenders.next(client.tty)

    return
  }
  if (event.type === 'pane.state') {
    panes.set(event.key, event.data as PaneState)
    paneRenders.next(event.key)

    return
  }
  if (event.type === 'client.state') {
    clients.set(event.key, event.data as ClientState)
    clientRenders.next(event.key)

    return
  }
  if (event.type === 'tmux.server') {
    server = event.data as ServerState
    for (const pane of [...panes.keys()]) if (!server.panes.includes(pane)) panes.delete(pane)
    for (const pane of [...agents.keys()]) if (!server.panes.includes(pane)) agents.delete(pane)
    for (const tty of [...clients.keys()]) if (!server.clients.includes(tty)) clients.delete(tty)
    tmux(['set-option', '-g', '@workstation-host', hostSegment()])
    for (const pane of panes.keys()) paneRenders.next(pane)
    for (const tty of clients.keys()) clientRenders.next(tty)
  }
}

const lines = createInterface({ input: process.stdin })
lines.on('line', (line) => {
  try {
    const event = JSON.parse(line) as Envelope
    if (typeof event.type === 'string' && typeof event.key === 'string') handle(event)
  } catch {
    // a line that is not an envelope
  }
})
