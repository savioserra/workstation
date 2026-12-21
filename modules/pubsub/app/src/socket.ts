// Where a socket lives, and what it takes to bind one: the single answer for
// every program on the bus — the bus itself and the consumers that bind their
// own socket. Node built-ins only: the tmux app gets this file copied in at
// build time, so it carries no dependency of its own.
import type { Stats } from 'node:fs'
import { lstat, mkdir, unlink } from 'node:fs/promises'
import { connect } from 'node:net'
import { dirname, join } from 'node:path'

// long enough for a loaded machine's accept queue, short enough that a dead
// path never hangs a unit's start
const PROBE_MS = 1_000

const unclaimable = (path: string, reason: string): Error =>
  new Error(`workstation-pubsub: ${path}: ${reason} — refusing to claim it`)

export const held = (path: string): Error =>
  new Error(`workstation-pubsub: ${path} is held by a live server — refusing a second instance`)

// the shared state directory: darwin has no login-session runtime directory,
// so the state home is the one place the bus, consumers and adapter agree on
const stateHome = (): string =>
  process.env.XDG_STATE_HOME ?? join(process.env.HOME ?? '/', '.local', 'state')

// the login session's runtime directory: the uid owns it, never the pid
export const runtimeDir = (): string => {
  if (process.platform === 'darwin') return stateHome()
  const declared = process.env.XDG_RUNTIME_DIR
  if (declared !== undefined) return declared
  const uid = process.getuid?.()
  if (uid === undefined) throw new Error('workstation-pubsub: no XDG_RUNTIME_DIR and no uid to derive it from')

  return `/run/user/${uid}`
}

export const defaultSocket = (name: string): string => join(runtimeDir(), 'workstation', name)

// is anything listening? a connection that is refused is the dead server's
// leftover; one that is accepted is a running instance
const probe = (path: string): Promise<'live' | 'stale'> =>
  new Promise<'live' | 'stale'>((resolve, reject) => {
    const client = connect(path)
    let settled = false
    const finish = (settle: () => void): void => {
      if (settled) return
      settled = true
      clearTimeout(timer)
      client.destroy()
      settle()
    }
    const timer = setTimeout(() => finish(() => reject(unclaimable(path, 'ETIMEDOUT'))), PROBE_MS)
    client.on('connect', () => finish(() => resolve('live')))
    client.on('error', (error: NodeJS.ErrnoException) =>
      error.code === 'ECONNREFUSED'
        ? finish(() => resolve('stale'))
        : finish(() => reject(unclaimable(path, error.code ?? error.message)))
    )
  })

// what the path itself is, following no symlink: null when there is nothing
const entryAt = async (path: string): Promise<Stats | null> => {
  try {
    return await lstat(path)
  } catch (error) {
    const code = (error as NodeJS.ErrnoException).code
    if (code === 'ENOENT') return null
    throw unclaimable(path, code ?? (error as Error).message)
  }
}

// the path a server is about to bind: free it only when it is a socket no one
// answers on. Anything else is somebody's data or somebody's instance, and the
// caller refuses rather than taking it.
export const claimSocket = async (path: string): Promise<void> => {
  const entry = await entryAt(path)
  if (entry === null) {
    // the parent is the runtime dir's own subtree: this session's alone
    await mkdir(dirname(path), { recursive: true, mode: 0o700 })

    return
  }
  if (!entry.isSocket()) throw new Error(`workstation-pubsub: ${path} exists and is not a socket — refusing to replace it`)

  if ((await probe(path)) === 'live') throw held(path)
  try {
    await unlink(path)
  } catch (error) {
    const code = (error as NodeJS.ErrnoException).code
    // a parallel claim that won the race leaves nothing to unlink
    if (code !== 'ENOENT') throw unclaimable(path, code ?? (error as Error).message)
  }
}
