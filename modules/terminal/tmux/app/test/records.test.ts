import assert from 'node:assert/strict'
import { test } from 'node:test'

import { Records, parseReport, reportBody, validId } from '../src/records.js'
import type { StatusRecord } from '../src/types.js'
import { Scanner } from '../src/scan.js'

const ESC = '\u001b'
const BEL = '\u0007'

// a report, narrowed: the tests that need a record assert the parse
const report = (body: string): { id: string | null; record: StatusRecord } => {
  const parsed = parseReport(body)
  if (parsed === null || parsed.type !== 'report') throw new Error(`not a report: ${body}`)

  return parsed
}

const feed = (chunks: string[]): ReturnType<Scanner['feed']> => {
  const scanner = new Scanner()

  return chunks.flatMap((chunk) => scanner.feed(chunk))
}

test('a report parses into its record', () => {
  const parsed = parseReport('state=blocked:kind=auth:app=opencode:progress=40:msg=VG9rZW4=')

  assert.deepEqual(parsed, {
    type: 'report',
    id: null,
    record: {
      id: 'blocked',
      state: 'blocked',
      kind: 'auth',
      progress: 40,
      app: 'opencode',
      title: null,
      msg: 'VG9rZW4='
    }
  })
})

test('an addressed report keeps its id, a clear reports one', () => {
  assert.equal(report('state=working:id=turn/1').id, 'turn/1')
  assert.deepEqual(parseReport('state=clear:id=turn'), { type: 'clear', id: 'turn' })
  assert.deepEqual(parseReport('state=clear'), { type: 'clear', id: null })
})

test('malformed reports are refused', () => {
  assert.equal(parseReport('state=busy'), null)
  assert.equal(parseReport(''), null)
  assert.equal(parseReport('state=working:id=' + 'a'.repeat(129)), null)
  assert.equal(parseReport(`state=working:msg=${'a'.repeat(2733)}`), null)
  // a value outside the protocol's set is dropped, the report stands
  assert.equal(report('state=working:app=a b').record.app, null)
})

test('an id is at most eight segments of thirty-two', () => {
  assert.equal(validId('turn/1/tool'), true)
  assert.equal(validId('a/b/c/d/e/f/g/h'), true)
  assert.equal(validId('a/b/c/d/e/f/g/h/i'), false)
  assert.equal(validId('a'.repeat(33)), false)
  assert.equal(validId('a b'), false)
  assert.equal(validId(''), false)
})

test('the most urgent record wins, the most recent among equals', () => {
  const records = new Records()
  records.apply(null, report('state=working:id=a').record)
  records.apply(null, report('state=done:id=b').record)
  records.apply(null, report('state=working:id=c').record)

  assert.equal(records.wanted()?.id, 'b')

  const tie = new Records()
  tie.apply(null, report('state=done:id=x').record)
  tie.apply(null, report('state=done:id=y').record)

  assert.equal(tie.wanted()?.id, 'y')
})

test('an addressed report replaces its record', () => {
  const records = new Records()
  records.apply(null, report('state=working:id=a').record)
  records.apply(null, report('state=done:id=a').record)

  assert.equal(records.list().length, 1)
  assert.equal(records.wanted()?.state, 'done')
})

test('clear removes the addressed record and everything beneath it', () => {
  const records = new Records()
  for (const id of ['turn', 'turn/1', 'turn/1/tool', 'other']) {
    records.apply(null, report(`state=working:id=${id}`).record)
  }

  assert.equal(records.clear('turn'), true)
  assert.deepEqual(
    records.list().map((entry) => entry.id),
    ['other']
  )
  assert.equal(records.clear('gone'), false)
  assert.equal(records.clear(null), true)
  assert.equal(records.list().length, 0)
})

test('a prompt ends the transient records', () => {
  const records = new Records()
  for (const body of ['state=working:id=a', 'state=blocked:id=b', 'state=done:id=c']) {
    records.apply(null, report(body).record)
  }

  assert.equal(records.dropTransient(), true)
  assert.deepEqual(
    records.list().map((entry) => entry.id),
    ['c']
  )
})

test('an app-less record inherits from its nearest ancestor', () => {
  const records = new Records()
  records.apply(null, report('state=working:id=turn:app=opencode').record)
  records.apply(null, report('state=blocked:kind=permission:id=turn/1').record)

  assert.equal(records.wanted()?.app, 'opencode')
})

test('the record set is capped', () => {
  const records = new Records()
  for (let index = 0; index < 300; index += 1) {
    records.apply(null, report(`state=working:id=r${index}`).record)
  }

  assert.equal(records.list().length, 256)
  assert.equal(records.list()[0]?.id, 'r44')
})

test('a report body carries what the terminal shows', () => {
  const records = new Records()
  records.apply(null, report('state=working:id=a:app=opencode:title=czow').record)
  const record = records.wanted()!
  const back = report(reportBody(record)).record

  // the outer terminal's report is flat: no id, the state names the record
  assert.equal(back.id, record.state)
  assert.equal(back.state, record.state)
  assert.equal(back.kind, record.kind)
  assert.equal(back.progress, record.progress)
  assert.equal(back.app, record.app)
  assert.equal(back.title, record.title)
  assert.equal(back.msg, record.msg)
})

test('a report is an event at either terminator', () => {
  assert.deepEqual(feed([`${ESC}]7501;state=working${BEL}`]), [{ kind: 'report', body: 'state=working' }])
  assert.deepEqual(feed([`${ESC}]7501;state=working${ESC}\\`]), [{ kind: 'report', body: 'state=working' }])
})

test('a prompt mark is an event', () => {
  assert.deepEqual(feed([`${ESC}]133;A${BEL}`]), [{ kind: 'prompt' }])
})

test('a report split across chunks is one event', () => {
  const first = `${ESC}]7501;state=wor`
  const second = `king:app=opencode${BEL}`

  assert.deepEqual(feed([first, second]), [{ kind: 'report', body: 'state=working:app=opencode' }])
})

test('a passthrough-wrapped report is decoded', () => {
  const payload = `${ESC}]7501;state=working${ESC}\\`
  const doubled = payload.replaceAll(ESC, ESC + ESC)
  const wrapped = `${ESC}Ptmux;${doubled}${ESC}\\`

  assert.deepEqual(feed([`${wrapped}\n`]), [{ kind: 'report', body: 'state=working' }])
})

test('a cut sequence never becomes an event', () => {
  assert.deepEqual(feed([`${ESC}]7501;state=working${ESC}]0;title${BEL}`]), [])
  assert.deepEqual(feed([`${ESC}]7501;state=wor`]), [])
})

test('malformed and oversized bodies are dropped', () => {
  assert.deepEqual(feed([`${ESC}]7501;state=wor\u0001king${BEL}`]), [])
  assert.deepEqual(feed([`${ESC}]7501;${'a'.repeat(4097)}${BEL}`]), [])
  assert.deepEqual(feed([`${ESC}]7501;?${BEL}`]), [])
})

test('a report per pane is kept apart by the caller', () => {
  const first = new Scanner()
  const second = new Scanner()

  assert.equal(first.feed(`${ESC}]7501;state=working:app=a${BEL}`).length, 1)
  assert.equal(second.feed(`${ESC}]7501;state=done:app=b${BEL}`).length, 1)
})
