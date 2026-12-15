// The bus's event and consumer shapes.
export const ENVELOPE_VERSION = 1

export type Envelope = {
  v: number
  type: string
  // the entity the event is about; retention keeps the last event per type and
  // key, so a pane's state does not overwrite another pane's
  key: string
  source: string
  ts: number
  id: string
  data: unknown
}

export type ConsumerKind = 'exec' | 'stream'

export type Consumer = {
  name: string
  events: string[]
  kind: ConsumerKind
  command: string[]
}

// a publisher's line: the bus fills in the envelope around it
export type Published = {
  type: string
  key?: string
  source?: string
  data?: unknown
  id?: string
  ts?: number
}
