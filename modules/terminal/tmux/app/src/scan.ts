// The pane stream's program-status events: one per OSC 7501 report and per
// OSC 133;A prompt mark. A sequence's body is read up to its terminator — BEL,
// or ESC \ — so an event is read as soon as its sequence completes; a body
// whose sequence is cut by anything else never becomes an event.
//
// A tmux passthrough wrapper (ESC P tmux; … ESC \) doubles every ESC of its
// payload: inside it an empty record between two ESCs is one payload ESC, and
// the payload's own ST arrives as ESC ESC \.
const ESC = '\u001b'
const BEL = '\u0007'
const BODY_LIMIT = 4096
const CONTROL = /[\u0001-\u001f\u007f]/

export type StreamEvent = { kind: 'report'; body: string } | { kind: 'prompt' }

type Pending = { kind: 'report' | 'prompt'; body: string }

export class Scanner {
  private rest = ''
  private pending: Pending | null = null
  private inDcs = false
  private afterPayloadEsc = false
  private prevRt = ''

  feed(chunk: string): StreamEvent[] {
    this.rest += chunk
    const events: StreamEvent[] = []
    let start = 0
    let index = 0
    while (index < this.rest.length) {
      const char = this.rest[index]!
      if (char !== ESC && char !== BEL) {
        index += 1
        continue
      }
      const rec = this.rest.slice(start, index)
      index += 1
      start = index
      this.record(rec, char, events)
      // the sequence terminator: the backslash that follows an ESC
      if (char === ESC && this.rest[index] === '\\') {
        index += 1
        start = index
        this.terminator(events)
      }
    }
    this.rest = this.rest.slice(start)

    return events
  }

  private record(rec: string, rt: string, events: StreamEvent[]): void {
    // the wrapper's introducer: ESC P tmux; ESC
    if (!this.inDcs && rt === ESC && rec.startsWith('Ptmux;')) {
      this.inDcs = true
      this.pending = null
      this.afterPayloadEsc = false
      this.prevRt = rt

      return
    }

    // a doubled ESC of the payload: an empty record between two ESCs
    if (this.inDcs && rec.length === 0 && rt === ESC && this.prevRt === ESC) {
      this.afterPayloadEsc = true
      this.prevRt = rt

      return
    }

    // a sequence cut by anything but its terminator
    this.pending = null

    let kind: 'report' | 'prompt' | null = null
    let body = ''
    if (rec.startsWith(']7501;')) {
      kind = 'report'
      body = rec.slice(6)
    } else if (rec.startsWith(']133;A')) {
      kind = 'prompt'
    }

    if (kind !== null) {
      if (rt === BEL) {
        if (body !== '?') this.emit({ kind, body }, events)
      } else {
        this.pending = { kind, body }
      }
    }
    this.prevRt = rt
    this.afterPayloadEsc = false
  }

  private terminator(events: StreamEvent[]): void {
    if (this.pending !== null) {
      if (this.pending.body !== '?') this.emit(this.pending, events)
      this.pending = null
    }
    // the wrapper's own terminator: a plain ESC followed by \
    if (this.inDcs && !this.afterPayloadEsc) this.inDcs = false
    this.afterPayloadEsc = false
    this.prevRt = ''
  }

  private emit(event: Pending, events: StreamEvent[]): void {
    if (event.body.length > BODY_LIMIT || CONTROL.test(event.body)) return
    events.push(event.kind === 'report' ? { kind: 'report', body: event.body } : { kind: 'prompt' })
  }
}
