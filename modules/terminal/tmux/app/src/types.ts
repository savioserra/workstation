// The shapes the tmux side publishes and renders.
export type ProgramState = 'idle' | 'working' | 'done' | 'blocked' | 'error'

export type BlockedKind = 'auth' | 'permission' | 'question'

export type StatusRecord = {
  id: string
  state: ProgramState
  kind: BlockedKind | null
  progress: number | null
  app: string | null
  title: string | null
  msg: string | null
}

// the report the outer terminal shows for a pane: the most urgent record
export type Wanted = StatusRecord

export type AgentState = {
  pane: string
  records: StatusRecord[]
  wanted: Wanted | null
}

export type PaneState = {
  pane: string
  session: string
  window: string
  index: string
  width: number
  title: string
  active: boolean
}

export type ClientState = {
  tty: string
  pane: string
  session: string
  created: string
  flags: string
  control: boolean
}

export type ServerState = {
  socket: string
  pid: string
  host: string
  sessions: string[]
  // the live sets, so a consumer prunes what left
  panes: string[]
  clients: string[]
}
