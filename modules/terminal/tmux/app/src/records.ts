// A pane's records: the OSC 7501 protocol's model, kept per pane.
import type { BlockedKind, ProgramState, StatusRecord, Wanted } from './types.js'

const RECORD_CAP = 256
const STATES: readonly ProgramState[] = ['idle', 'working', 'done', 'blocked', 'error']
const KINDS: readonly BlockedKind[] = ['auth', 'permission', 'question']
const URGENCY: Record<ProgramState, number> = { blocked: 1, error: 2, done: 3, working: 4, idle: 5 }

const isState = (value: string): value is ProgramState => (STATES as readonly string[]).includes(value)
const isKind = (value: string): value is BlockedKind => (KINDS as readonly string[]).includes(value)

// an id: up to 8 segments of up to 32 [A-Za-z0-9_.+-], 128 bytes in all
export const validId = (id: string): boolean => {
  if (id.length === 0 || id.length > 128) return false
  let rest = `${id}/`
  let levels = 0
  while (rest.length > 0) {
    const index = rest.indexOf('/')
    const segment = rest.slice(0, index)
    rest = rest.slice(index + 1)
    levels += 1
    if (levels > 8) return false
    if (segment.length === 0 || segment.length > 32) return false
    if (!/^[A-Za-z0-9_.+-]+$/.test(segment)) return false
  }

  return true
}

const isValue = (value: string): boolean => /^[A-Za-z0-9_.,+/=-]*$/.test(value)

export type Parsed =
  | { type: 'report'; id: string | null; record: StatusRecord }
  | { type: 'clear'; id: string | null }

// one report body (`state=working:app=opencode:msg=…`) to a record or a clear
export const parseReport = (body: string): Parsed | null => {
  const fields = new Map<string, string>()
  let id: string | null = null
  for (const pair of body.split(':')) {
    const split = pair.indexOf('=')
    if (split <= 0) continue
    const key = pair.slice(0, split).trim()
    const value = pair.slice(split + 1).trim()
    if (key.length === 0 || key.length > 16 || !/^[a-z]+$/.test(key)) continue
    if (key === 'id') {
      if (value.length > 0 && !isValue(value)) return null
      id = value.length > 0 ? value : null
      continue
    }
    if (!isValue(value)) continue
    fields.set(key, value)
  }

  const state = fields.get('state') ?? ''
  if (state === 'clear') return { type: 'clear', id }
  if (!isState(state)) return null
  if (id !== null && !validId(id)) return null

  const kindValue = fields.get('kind') ?? ''
  const progressValue = fields.get('progress') ?? ''
  const progress = /^\d+$/.test(progressValue) && Number(progressValue) <= 100 ? Number(progressValue) : null
  const app = fields.get('app') ?? ''
  const title = fields.get('title') ?? ''
  const msg = fields.get('msg') ?? ''
  if (app.length > 32 || title.length > 256 || msg.length > 2732) return null

  return {
    type: 'report',
    id,
    record: {
      id: id ?? state,
      state,
      kind: state === 'blocked' && isKind(kindValue) ? kindValue : null,
      progress: state === 'working' || state === 'blocked' ? progress : null,
      app: /^[A-Za-z0-9_.+-]+$/.test(app) ? app : null,
      title: title.length > 0 ? title : null,
      msg: msg.length > 0 ? msg : null
    }
  }
}

export class Records {
  private readonly entries: StatusRecord[] = []

  // the addressed record is replaced whole; with no id the record's own id
  apply(id: string | null, record: StatusRecord): void {
    const addressed = id ?? record.id
    const index = this.entries.findIndex((entry) => entry.id === addressed)
    if (index >= 0) this.entries.splice(index, 1)
    this.entries.push(record)
    while (this.entries.length > RECORD_CAP) this.entries.shift()
  }

  // clear removes the addressed record and everything beneath it, and with no
  // id every record
  clear(id: string | null): boolean {
    const before = this.entries.length
    if (id === null) {
      this.entries.length = 0
    } else {
      for (let index = this.entries.length - 1; index >= 0; index -= 1) {
        const entry = this.entries[index]!
        if (entry.id === id || entry.id.startsWith(`${id}/`)) this.entries.splice(index, 1)
      }
    }

    return this.entries.length !== before
  }

  // a new shell prompt: working and blocked records end with the program
  dropTransient(): boolean {
    const before = this.entries.length
    for (let index = this.entries.length - 1; index >= 0; index -= 1) {
      const state = this.entries[index]!.state
      if (state === 'working' || state === 'blocked') this.entries.splice(index, 1)
    }

    return this.entries.length !== before
  }

  list(): StatusRecord[] {
    return [...this.entries]
  }

  // the most urgent record, the most recent one among equals; an app-less
  // record inherits from its nearest ancestor
  wanted(): Wanted | null {
    let best: StatusRecord | null = null
    for (const entry of this.entries) {
      if (best === null || URGENCY[entry.state] <= URGENCY[best.state]) best = entry
    }
    if (best === null) return null

    let app = best.app
    if (app === null) {
      let id = best.id
      while (app === null && id.includes('/')) {
        id = id.slice(0, id.lastIndexOf('/'))
        app = this.entries.find((entry) => entry.id === id)?.app ?? null
      }
    }

    return { ...best, app }
  }
}

export const reportBody = (wanted: Wanted): string => {
  const parts = [`state=${wanted.state}`]
  if (wanted.kind !== null) parts.push(`kind=${wanted.kind}`)
  if (wanted.progress !== null) parts.push(`progress=${wanted.progress}`)
  if (wanted.app !== null) parts.push(`app=${wanted.app}`)
  if (wanted.title !== null) parts.push(`title=${wanted.title}`)
  if (wanted.msg !== null) parts.push(`msg=${wanted.msg}`)

  return parts.join(':')
}
