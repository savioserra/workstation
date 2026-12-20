#!/usr/bin/env node
// The tmux adapter: what a pane's programs report (OSC 7501) and what the
// server's own state says, published to the bus.
// | Source | Carries |
// | --- | --- |
// | one collector per pane (`pipe-pane -O`, only on a pane with no pipe) | that pane's output |
// | the hooks control mode cannot see | pane titles, client attach/detach, client focus |
// | a poll | the server pid, the pane and client sets, the collectors |
//
// A control-mode connection per session was the first design and is not used:
// with one attached, tmux ended the active pane's shell when a terminal
// client attached (the pane's process exited 0 while the client was live).
import { execFileSync } from 'node:child_process'
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { connect, createServer, type Socket } from 'node:net'
import { hostname } from 'node:os'
import { join } from 'node:path'
import { Subject, auditTime, distinctUntilChanged, groupBy, mergeMap } from 'rxjs'

import { collectorAction } from './collectors.js'
import { Publisher, type Published } from './publish.js'
// the bus's own socket discovery and claim, copied in at build time
import { claimSocket, defaultSocket, held } from './pubsub-socket.js'
import { Records, parseReport } from './records.js'
import { Scanner } from './scan.js'
import type { AgentState, ClientState, PaneState, ServerState } from './types.js'

const SETTLE_MS = 150
const POLL_MS = 5_000
const SEP = '\u001f'

const USAGE = `workstation-tmux-adapter run [--bus <path>] [--tmux <path>] [--own <path>] [--state <dir>] [--poll <ms>]
workstation-tmux-adapter collect <pane> [--own <path>]
workstation-tmux-adapter event <name> [pane] [--own <path>]`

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

const { positional, flags } = parseArgs(process.argv.slice(2))
const busPath = flags.get('--bus') ?? process.env.WORKSTATION_PUBSUB_SOCKET ?? defaultSocket('pubsub.sock')
const ownPath = flags.get('--own') ?? defaultSocket('tmux-adapter.sock')
const tmuxPath = flags.get('--tmux') ?? process.env.WORKSTATION_TMUX_SOCKET ?? ''
const stateDir =
  flags.get('--state') ??
  join(process.env.XDG_STATE_HOME ?? join(process.env.HOME ?? '/root', '.local', 'state'), 'workstation', 'tmux-adapter')
const pollMs = Number(flags.get('--poll') ?? POLL_MS)

const command = positional[0]

if (command === 'event') {
  // a hook's call: one line to the running adapter, no reply
  const client = connect(ownPath, () => client.end(`event ${positional.slice(1).join(' ')}\n`))
  client.on('error', () => process.exit(0))
} else if (command === 'collect') {
  // a pane's output on stdin, base64-framed to the running adapter
  const pane = positional[1] ?? ''
  if (pane.length === 0) {
    console.error(USAGE)
    process.exit(2)
  }
  const client = connect(ownPath, () => {
    process.stdin.on('data', (chunk: Buffer) => {
      client.write(`${pane} ${chunk.toString('base64')}\n`)
    })
    process.stdin.on('end', () => client.end())
  })
  client.on('error', () => process.exit(0))
} else if (command === 'run') {
  // a refusal to claim the adapter's own socket is one line and a non-zero exit
  run().catch((error: Error) => {
    console.error(error.message)
    process.exit(1)
  })
} else {
  console.error(USAGE)
  process.exit(2)
}

async function run(): Promise<void> {
  const tmuxArgs = (args: string[]): string[] => (tmuxPath.length > 0 ? ['-S', tmuxPath, ...args] : args)

  // no server yet, or one that went away: an empty answer, never a crash
  const tmux = (args: string[]): string => {
    try {
      return execFileSync('tmux', tmuxArgs(args), { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trimEnd()
    } catch {
      return ''
    }
  }

  const host = process.env.WORKSTATION_HOST ?? hostname().split('.')[0] ?? ''
  const changes = new Subject<Published>()
  const records = new Map<string, Records>()
  const scanners = new Map<string, Scanner>()
  const panes = new Map<string, PaneState>()
  const clients = new Map<string, ClientState>()
  // the panes this adapter pipes, and the generation that piped them; the
  // collector command is the generation's own program
  const collectors = new Map<string, string>()
  const generation = process.env.WORKSTATION_TMUX_ADAPTER ?? process.argv[1] ?? 'workstation-tmux-adapter'
  let server: ServerState = { socket: tmuxPath, pid: '', host, sessions: [], panes: [], clients: [] }

  const agentState = (pane: string, set: Records): AgentState => ({ pane, records: set.list(), wanted: set.wanted() })

  const snapshot = (): Published[] => {
    const events: Published[] = [
      { type: 'tmux.server', key: server.socket, data: server },
      ...[...panes.values()].map((pane) => ({ type: 'pane.state', key: pane.pane, data: pane })),
      ...[...clients.values()].map((client) => ({ type: 'client.state', key: client.tty, data: client }))
    ]
    for (const [pane, set] of records) events.push({ type: 'agent.state', key: pane, data: agentState(pane, set) })

    return events
  }

  const publisher = new Publisher(busPath, 'tmux', snapshot)
  changes
    .pipe(
      groupBy((change) => `${change.type}\u0000${change.key}`),
      mergeMap((group) =>
        group.pipe(
          distinctUntilChanged((a, b) => JSON.stringify(a.data) === JSON.stringify(b.data)),
          auditTime(SETTLE_MS)
        )
      )
    )
    .subscribe((change) => publisher.publish(change))

  const emit = (event: Published): void => {
    changes.next(event)
  }

  const refreshPane = (pane: string): void => {
    const fields = tmux([
      'display-message',
      '-p',
      '-t',
      pane,
      ['#{pane_id}', '#{session_name}', '#{window_index}', '#{window_name}', '#{pane_width}', '#{pane_title}', '#{pane_active}'].join(SEP)
    ]).split(SEP)
    const id = fields[0]
    if (id === undefined || id.length === 0) return
    const state: PaneState = {
      pane: id,
      session: fields[1] ?? '',
      index: fields[2] ?? '',
      window: fields[3] ?? '',
      width: Number(fields[4] ?? 0) || 0,
      title: fields[5] ?? '',
      active: fields[6] === '1'
    }
    panes.set(id, state)
    emit({ type: 'pane.state', key: id, data: state })
  }

  const refreshPanes = (): void => {
    const live = new Set(
      tmux(['list-panes', '-a', '-F', '#{pane_id}'])
        .split('\n')
        .filter((line) => line.length > 0)
    )
    for (const pane of [...panes.keys()]) if (!live.has(pane)) panes.delete(pane)
    for (const pane of live) refreshPane(pane)
  }

  const refreshClients = (): void => {
    const lines = tmux([
      'list-clients',
      '-F',
      ['#{client_tty}', '#{pane_id}', '#{session_name}', '#{client_created}', '#{client_flags}', '#{client_control_mode}'].join(SEP)
    ]).split('\n')
    const live = new Set<string>()
    for (const line of lines) {
      if (line.length === 0) continue
      const [tty, pane, session, created, clientFlags, control] = line.split(SEP)
      if (tty === undefined || tty.length === 0) continue
      live.add(tty)
      const state: ClientState = {
        tty,
        pane: pane ?? '',
        session: session ?? '',
        created: created ?? '',
        flags: clientFlags ?? '',
        control: control === '1'
      }
      clients.set(tty, state)
      emit({ type: 'client.state', key: tty, data: state })
    }
    for (const tty of [...clients.keys()]) if (!live.has(tty)) clients.delete(tty)
  }

  const refreshServer = (): boolean => {
    const pid = tmux(['display-message', '-p', '#{pid}'])
    const sessions = tmux(['list-sessions', '-F', '#{session_name}'])
      .split('\n')
      .filter((line) => line.length > 0)
    const changed = pid !== server.pid
    server = { socket: tmuxPath, pid, host, sessions, panes: [...panes.keys()], clients: [...clients.keys()] }
    emit({ type: 'tmux.server', key: server.socket, data: server })

    return changed
  }

  const applyOutput = (pane: string, data: string): void => {
    let scanner = scanners.get(pane)
    if (scanner === undefined) {
      scanner = new Scanner()
      scanners.set(pane, scanner)
    }
    let set = records.get(pane)
    if (set === undefined) {
      set = new Records()
      records.set(pane, set)
    }
    for (const event of scanner.feed(data)) {
      let changed = false
      if (event.kind === 'prompt') {
        changed = set.dropTransient()
      } else {
        const parsed = parseReport(event.body)
        if (parsed === null) continue
        if (parsed.type === 'clear') {
          changed = set.clear(parsed.id)
        } else {
          set.apply(parsed.id, parsed.record)
          changed = true
        }
      }
      if (changed) emit({ type: 'agent.state', key: pane, data: agentState(pane, set) })
    }
  }

  let refreshTimer: NodeJS.Timeout | null = null
  const scheduleRefresh = (): void => {
    if (refreshTimer !== null) return
    refreshTimer = setTimeout(() => {
      refreshTimer = null
      refreshPanes()
      refreshClients()
      if (refreshServer()) registerHooks()
      ensureCollectors()
    }, SETTLE_MS)
  }

  // one collector per pane; a pane piped by anything else is never touched,
  // and a collector of an earlier generation is replaced by this one
  // (src/collectors.ts holds the decision)
  const collectorFile = join(stateDir, 'collectors')

  const loadCollectors = (): void => {
    try {
      for (const line of readFileSync(collectorFile, 'utf8').split('\n')) {
        const [pane, piped] = line.split(' ')
        if (pane !== undefined && pane.length > 0 && piped !== undefined) collectors.set(pane, piped)
      }
    } catch {
      // no state yet
    }
  }

  const saveCollectors = (): void => {
    mkdirSync(stateDir, { recursive: true })
    const body = [...collectors].map(([pane, piped]) => `${pane} ${piped}`).join('\n')
    writeFileSync(collectorFile, body.length > 0 ? `${body}\n` : '')
  }

  // the earlier bridge's collector for a pane of THIS server: adopted on the
  // first run, so a pane it piped is not left with a collector that writes
  // nowhere; any other pipe is never touched
  const oldCollector = (pane: string, socketPath: string): boolean => {
    if (socketPath.length === 0) return false
    for (const entry of readdirSync('/proc')) {
      if (!/^\d+$/.test(entry)) continue
      try {
        const cmdline = readFileSync(`/proc/${entry}/cmdline`, 'utf8').split('\u0000').join(' ')
        if (cmdline.includes('workstation-tmux-status') && cmdline.includes(`collect ${socketPath} ${pane}`)) return true
      } catch {
        // a process that went away
      }
    }

    return false
  }

  const ensureCollectors = (): void => {
    if (server.pid.length === 0) return
    const socketPath = tmux(['display-message', '-p', '#{socket_path}'])
    const out = tmux(['list-panes', '-a', '-F', ['#{pane_id}', '#{pane_pipe}'].join(SEP)])
    const live = new Set<string>()
    let changed = false
    for (const line of out.split('\n')) {
      if (line.length === 0) continue
      const [pane, pipe] = line.split(SEP)
      if (pane === undefined || pane.length === 0) continue
      live.add(pane)
      const recorded = collectors.get(pane) ?? null
      const piped = pipe === '1'
      // the /proc scan is a scan: only where the adoption it answers is live
      const adoptable = recorded === null && piped && oldCollector(pane, socketPath)
      const action = collectorAction({ recorded, generation, piped, oldCollector: adoptable })
      if (action === 'skip') continue
      // repipe takes back a pane whose pipe went away: `-o` installs nothing
      // over a pipe that arrived since the query, and the next pass decides
      // on that pane again
      const open = action === 'repipe' ? ['-O', '-o'] : ['-O']
      tmux(['pipe-pane', ...open, '-t', pane, `${generation} collect ${pane} --own ${ownPath}`])
      collectors.set(pane, generation)
      changed = true
    }
    for (const pane of [...collectors.keys()]) {
      if (!live.has(pane)) {
        collectors.delete(pane)
        changed = true
      }
    }
    if (changed) saveCollectors()
  }

  const registerHooks = (): void => {
    if (server.pid.length === 0) return
    const self = process.argv[1] ?? 'workstation-tmux-adapter'
    for (const hook of ['pane-title-changed', 'client-attached', 'client-detached', 'client-focus-in', 'client-focus-out']) {
      tmux(['set-hook', '-g', hook, `run-shell '${self} event ${hook} #{pane_id} --own ${ownPath}'`])
    }
  }

  // the collectors' and hooks' socket: one line per call, nothing read back
  await claimSocket(ownPath)
  const own = createServer((socket: Socket) => {
    let buffer = ''
    socket.setEncoding('utf8')
    socket.on('error', () => {})
    socket.on('data', (chunk: string) => {
      buffer += chunk
      for (let index = buffer.indexOf('\n'); index >= 0; index = buffer.indexOf('\n')) {
        const line = buffer.slice(0, index)
        buffer = buffer.slice(index + 1)
        if (line.startsWith('event ')) {
          const [, name, pane] = line.split(' ')
          if (name === 'pane-title-changed' && pane !== undefined && pane.length > 0) refreshPane(pane)
          else scheduleRefresh()
          continue
        }
        const space = line.indexOf(' ')
        if (space <= 0) continue
        applyOutput(line.slice(0, space), Buffer.from(line.slice(space + 1), 'base64').toString('utf8'))
      }
    })
  })
  // a bind that loses the race to another adapter is a refusal, not a replace
  own.on('error', (error: NodeJS.ErrnoException) => {
    console.error(error.code === 'EADDRINUSE' ? held(ownPath).message : error.message)
    process.exit(1)
  })
  own.listen(ownPath)

  loadCollectors()
  refreshPanes()
  refreshClients()
  refreshServer()
  registerHooks()
  ensureCollectors()
  const poll = setInterval(scheduleRefresh, pollMs)

  const stop = (): void => {
    clearInterval(poll)
    own.close()
    publisher.stop()
    process.exit(0)
  }
  process.on('SIGTERM', stop)
  process.on('SIGINT', stop)
}
