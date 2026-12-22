import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { mkdirSync, mkdtempSync } from 'node:fs'
import { createServer, type Socket } from 'node:net'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { test } from 'node:test'

const bin = process.env.WORKSTATION_PUBSUB_BIN ?? ''

type Result = { status: number | null; stdout: string; stderr: string }

const run = (args: string[], env: NodeJS.ProcessEnv = process.env): Promise<Result> =>
  new Promise<Result>((resolve, reject) => {
    assert.notEqual(bin, '', 'WORKSTATION_PUBSUB_BIN names the shipped CLI')
    const child = spawn(bin, args, { env, stdio: ['ignore', 'pipe', 'pipe'] })
    let stdout = ''
    let stderr = ''
    child.stdout.setEncoding('utf8')
    child.stderr.setEncoding('utf8')
    child.stdout.on('data', (chunk: string) => {
      stdout += chunk
    })
    child.stderr.on('data', (chunk: string) => {
      stderr += chunk
    })
    child.on('error', reject)
    child.on('close', (status) => resolve({ status, stdout, stderr }))
  })

const scratch = (name: string): string => mkdtempSync(join(tmpdir(), `pubsub-publish-${name}-`))

const until = async (check: () => boolean, what: string): Promise<void> => {
  for (let attempt = 0; attempt < 150; attempt += 1) {
    if (check()) return
    await new Promise((resolve) => setTimeout(resolve, 20))
  }
  throw new Error(`never: ${what}`)
}

const capture = async (socket: string): Promise<{ lines: string[]; close: () => Promise<void> }> => {
  mkdirSync(dirname(socket), { recursive: true })
  const lines: string[] = []
  const server = createServer((connection: Socket) => {
    let body = ''
    connection.setEncoding('utf8')
    connection.on('data', (chunk: string) => {
      body += chunk
      for (let index = body.indexOf('\n'); index >= 0; index = body.indexOf('\n')) {
        lines.push(body.slice(0, index))
        body = body.slice(index + 1)
      }
      connection.end()
    })
  })
  await new Promise<void>((resolve, reject) => {
    server.once('error', reject)
    server.listen(socket, () => resolve())
  })

  return {
    lines,
    close: () => new Promise<void>((resolve) => server.close(() => resolve()))
  }
}

test('publish: one minimal event reaches the socket, options interspersed', async () => {
  const dir = scratch('event')
  const socket = join(dir, 'pubsub.sock')
  const seen = await capture(socket)
  try {
    const args = [
      'publish',
      '--key=%2',
      'agent.state',
      '--source',
      'probe',
      '{"state":"working"}',
      `--socket=${socket}`
    ]
    const result = await run(args)
    assert.equal(result.status, 0, result.stderr)
    assert.equal(result.stderr, '')
    await until(() => seen.lines.length === 1, 'the published event')
    assert.equal(seen.lines.length, 1)
    assert.equal(seen.lines[0]?.endsWith('\n'), false)
    const event = JSON.parse(seen.lines[0] ?? '') as Record<string, unknown>
    assert.equal(event.type, 'agent.state')
    assert.equal(event.key, '%2')
    assert.equal(event.source, 'probe')
    assert.deepEqual(event.data, { state: 'working' })
    assert.equal('id' in event, false)
    assert.equal('ts' in event, false)
  } finally {
    await seen.close()
  }
})

test('publish: the type, source and socket defaults follow the CLI', async () => {
  const dir = scratch('defaults')
  const runtime = join(dir, 'runtime')
  const state = join(dir, 'state')
  const socket = process.platform === 'darwin' ? join(state, 'workstation', 'pubsub.sock') : join(runtime, 'workstation', 'pubsub.sock')
  const seen = await capture(socket)
  try {
    const env: NodeJS.ProcessEnv = { ...process.env, XDG_RUNTIME_DIR: runtime, XDG_STATE_HOME: state }
    delete env.WORKSTATION_PUBSUB_SOCKET
    delete env.WORKSTATION_PUBSUB_SOURCE
    const result = await run(['publish', 'theme.changed', '{"name":"light"}'], env)
    assert.equal(result.status, 0, result.stderr)
    await until(() => seen.lines.length === 1, 'the published event')
    const event = JSON.parse(seen.lines[0] ?? '') as Record<string, unknown>
    assert.equal(event.type, 'theme.changed')
    // the bus defaults a missing key to the event type
    assert.equal('key' in event, false)
    assert.equal(event.source, 'cli')
    assert.deepEqual(event.data, { name: 'light' })

    const sourced = await run(
      ['publish', 'theme.changed', '--socket', socket],
      { ...env, WORKSTATION_PUBSUB_SOURCE: 'env-source' }
    )
    assert.equal(sourced.status, 0, sourced.stderr)
    await until(() => seen.lines.length === 2, 'the second event')
    const second = JSON.parse(seen.lines[1] ?? '') as Record<string, unknown>
    assert.equal(second.source, 'env-source')
    assert.equal(second.data, null)
  } finally {
    await seen.close()
  }
})

test('publish: a socket in the environment is the fallback to --socket', async () => {
  const dir = scratch('env-socket')
  const socket = join(dir, 'chosen.sock')
  const seen = await capture(socket)
  try {
    const env: NodeJS.ProcessEnv = { ...process.env, WORKSTATION_PUBSUB_SOCKET: socket }
    const result = await run(['publish', 'theme.changed', '{"name":"dark"}'], env)
    assert.equal(result.status, 0, result.stderr)
    await until(() => seen.lines.length === 1, 'the published event')

    const ignored = join(dir, 'missing.sock')
    const override = await run(['publish', 'theme.changed', '--socket', ignored], env)
    assert.equal(override.status, 1)
    assert.ok(override.stderr.startsWith(`workstation-pubsub: ${ignored}: `), override.stderr)
  } finally {
    await seen.close()
  }
})

test('publish: bad JSON is refused before the socket and answers status 2', async () => {
  const dir = scratch('json')
  const socket = join(dir, 'absent.sock')
  const result = await run(['publish', 'theme.changed', '{bad', '--socket', socket])
  assert.equal(result.status, 2)
  assert.equal(result.stderr, 'workstation-pubsub: the payload is not JSON\n')
})

test('publish: a socket failure names the path and answers status 1', async () => {
  const dir = scratch('socket')
  const socket = join(dir, 'absent.sock')
  const result = await run(['publish', 'theme.changed', '{"name":"dark"}', '--socket', socket])
  assert.equal(result.status, 1)
  assert.ok(result.stderr.startsWith(`workstation-pubsub: ${socket}: `), result.stderr)
  assert.ok(result.stderr.trim().length > `workstation-pubsub: ${socket}: `.length)
})

test('publish: help and other verbs still come from the Node CLI', async () => {
  const help = await run(['publish', '--help'])
  assert.equal(help.status, 0)
  assert.match(help.stdout, /one event to the socket, no reply/)
  const missing = await run(['publish'])
  assert.equal(missing.status, 1)
  assert.match(missing.stderr, /missing required argument 'type'/)
})
