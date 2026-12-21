import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { existsSync, lstatSync, mkdtempSync, readFileSync, statSync, symlinkSync, writeFileSync } from 'node:fs'
import { connect, createServer, type Socket } from 'node:net'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

import { Bus } from '../src/bus.js'
import { listen } from '../src/server.js'
import { claimSocket, defaultSocket, held, runtimeDir } from '../src/socket.js'

const self = fileURLToPath(import.meta.url)

// This file is its own fixture: a child of it reports the discovery a
// different pid sees, or binds a path and waits to be killed.
const role = process.env.WORKSTATION_SOCKET_FIXTURE

if (role === 'discovery') {
  process.stdout.write(
    JSON.stringify({ dir: runtimeDir(), socket: defaultSocket('pubsub.sock'), pid: process.pid, uid: process.getuid?.() })
  )
  process.exit(0)
}

if (role === 'hold') {
  createServer(() => {}).listen(process.argv[2] ?? '', () => process.stdout.write('ready\n'))
  // killed by the parent: the bound path is left behind, stale
  await new Promise(() => {})
}

type Discovery = { dir: string; socket: string; pid: number; uid: number }

const scratch = (name: string): string => mkdtempSync(join(tmpdir(), `pubsub-${name}-`))

const serving = async (path: string): Promise<{ close: () => Promise<void> }> => {
  const server = createServer((connection: Socket) => {
    // the claim's probe connects and drops: a reset is this server's normal day
    connection.on('error', () => {})
    connection.end('alive\n')
  })
  await new Promise<void>((resolve) => server.listen(path, resolve))

  return { close: () => new Promise<void>((resolve) => server.close(() => resolve())) }
}

const roundTrip = (path: string): Promise<string> =>
  new Promise<string>((resolve, reject) => {
    const client = connect(path)
    let body = ''
    client.setEncoding('utf8')
    client.on('data', (chunk: string) => {
      body += chunk
    })
    client.on('end', () => resolve(body))
    client.on('error', reject)
  })

const accepts = (path: string): Promise<boolean> =>
  new Promise<boolean>((resolve) => {
    const client = connect(path)
    client.on('connect', () => {
      client.destroy()
      resolve(true)
    })
    client.on('error', () => {
      client.destroy()
      resolve(false)
    })
  })

const untilBound = async (path: string): Promise<void> => {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    if (await accepts(path)) return
    await new Promise((resolve) => setTimeout(resolve, 20))
  }
  throw new Error(`never bound: ${path}`)
}

test('discovery: the runtime dir is the uid, never the pid', () => {
  const env: NodeJS.ProcessEnv = { ...process.env, WORKSTATION_SOCKET_FIXTURE: 'discovery' }
  delete env.XDG_RUNTIME_DIR
  const seen = JSON.parse(execFileSync(process.execPath, [self], { env, encoding: 'utf8' })) as Discovery

  assert.equal(seen.dir, `/run/user/${seen.uid}`)
  assert.notEqual(seen.dir, `/run/user/${seen.pid}`)
  assert.equal(seen.socket, `/run/user/${seen.uid}/workstation/pubsub.sock`)
})

test('discovery: a declared runtime dir is taken as it stands', () => {
  const declared = scratch('declared')
  const env: NodeJS.ProcessEnv = { ...process.env, WORKSTATION_SOCKET_FIXTURE: 'discovery', XDG_RUNTIME_DIR: declared }
  const seen = JSON.parse(execFileSync(process.execPath, [self], { env, encoding: 'utf8' })) as Discovery

  assert.equal(seen.dir, declared)
  assert.equal(seen.socket, join(declared, 'workstation', 'pubsub.sock'))
})

test('discovery: darwin resolves the state home and ignores the runtime dir', () => {
  const state = scratch('darwin-state')
  const runtime = scratch('darwin-runtime')
  const original = process.platform
  const previousState = process.env.XDG_STATE_HOME
  const previousRuntime = process.env.XDG_RUNTIME_DIR
  process.env.XDG_STATE_HOME = state
  process.env.XDG_RUNTIME_DIR = runtime
  Object.defineProperty(process, 'platform', { value: 'darwin' })
  try {
    assert.equal(runtimeDir(), state)
    assert.equal(defaultSocket('pubsub.sock'), join(state, 'workstation', 'pubsub.sock'))
  } finally {
    Object.defineProperty(process, 'platform', { value: original })
    if (previousState === undefined) delete process.env.XDG_STATE_HOME
    else process.env.XDG_STATE_HOME = previousState
    if (previousRuntime === undefined) delete process.env.XDG_RUNTIME_DIR
    else process.env.XDG_RUNTIME_DIR = previousRuntime
  }
})

test('claim: a missing path is claimed and the bus binds on it', async () => {
  const dir = scratch('missing')
  const socket = join(dir, 'workstation', 'pubsub.sock')
  await claimSocket(socket)

  assert.equal(existsSync(socket), false)
  assert.equal(statSync(dirname(socket)).mode & 0o777, 0o700)

  const running = new Bus({ socket, stateDir: join(dir, 'state'), historyDays: 1, memoryLimit: 8 })
  running.start()
  try {
    await untilBound(socket)
    assert.equal(lstatSync(socket).isSocket(), true)
  } finally {
    running.stop()
  }
})

test('claim: a live server keeps its path and keeps serving', async () => {
  const dir = scratch('live')
  const socket = join(dir, 'pubsub.sock')
  const first = await serving(socket)
  try {
    await assert.rejects(claimSocket(socket), /is held by a live server/)
    assert.equal(lstatSync(socket).isSocket(), true)
    assert.equal(await roundTrip(socket), 'alive\n')
  } finally {
    await first.close()
  }
})

test('claim: a stale socket a dead server left behind is unlinked', async () => {
  const dir = scratch('stale')
  const socket = join(dir, 'pubsub.sock')
  const env: NodeJS.ProcessEnv = { ...process.env, WORKSTATION_SOCKET_FIXTURE: 'hold' }
  const holder = spawn(process.execPath, [self, socket], { env, stdio: ['ignore', 'pipe', 'inherit'] })
  const out = holder.stdout
  assert.notEqual(out, null)
  await new Promise<void>((resolve, reject) => {
    out?.setEncoding('utf8')
    out?.on('data', (chunk: string) => {
      if (chunk.includes('ready')) resolve()
    })
    holder.on('exit', () => reject(new Error('the holder never bound')))
  })

  holder.kill('SIGKILL')
  await new Promise<void>((resolve) => holder.on('exit', () => resolve()))
  assert.equal(lstatSync(socket).isSocket(), true)

  await claimSocket(socket)
  assert.equal(existsSync(socket), false)
})

test('claim: a regular file at the path is refused and kept', async () => {
  const dir = scratch('file')
  const socket = join(dir, 'pubsub.sock')
  writeFileSync(socket, 'not a socket\n')

  await assert.rejects(claimSocket(socket), /exists and is not a socket/)
  assert.equal(readFileSync(socket, 'utf8'), 'not a socket\n')
})

test('claim: a symlink at the path is refused and its target untouched', async () => {
  const dir = scratch('symlink')
  const socket = join(dir, 'pubsub.sock')
  const target = join(dir, 'target')
  writeFileSync(target, 'target bytes\n')
  symlinkSync(target, socket)

  await assert.rejects(claimSocket(socket), /exists and is not a socket/)
  assert.equal(lstatSync(socket).isSymbolicLink(), true)
  assert.equal(readFileSync(target, 'utf8'), 'target bytes\n')
})

test('bind: a second bus over a held path is refused and unlinks nothing', async () => {
  const dir = scratch('race')
  const socket = join(dir, 'pubsub.sock')
  const first = await serving(socket)
  try {
    const refused = await new Promise<Error>((resolve) => {
      listen(socket).subscribe({ error: (error: Error) => resolve(error) })
    })
    assert.match(refused.message, /is held by a live server/)

    // and what a bind that lost the claim's own race reports: the same
    // refusal, the path left exactly as the holder bound it
    const taken = await new Promise<NodeJS.ErrnoException>((resolve) => {
      const second = createServer()
      second.on('error', (error: NodeJS.ErrnoException) => resolve(error))
      second.listen(socket)
    })
    assert.equal(taken.code, 'EADDRINUSE')
    assert.match(held(socket).message, /is held by a live server/)

    assert.equal(lstatSync(socket).isSocket(), true)
    assert.equal(await roundTrip(socket), 'alive\n')
  } finally {
    await first.close()
  }
})
