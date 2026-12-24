// agent-speak — OpenCode Effect plugin
//
// Lets any OpenCode agent speak out loud on this Mac, and automatically
// speaks a short summary at the end of every turn.
//
// File map:
//   CONFIG         paths, constants, host-effect compatibility helpers
//   LOGGING        debug.log writer (gated chatter, always-on failures)
//   SETTINGS       ~/.config/agent-speak/settings.json loader
//   SUMMARIZER     pure text → speakable-summary function
//   TOOLS          `speak` and `hush` tool registration
//   AUTO-SPEAK     turn-end event consumer + supervisor
//
// The audio engine lives outside this file: ~/.local/bin/agent-speak
// (shell) → ~/.local/share/agent-speak/speak.py (Kokoro via kokoro-onnx,
// `say` fallback, secret redaction, lock-serialized afplay playback).
// CLI contract: agent-speak "<text>" [--voice V] [--speed N] [--interrupt]
//               agent-speak --stop | --list-voices
//
// Runtime quirks this code works around (see README.md):
//   - Host Effect (v4) has no catchAllCause: fallible effects are bridged
//     through runPromise + tryPromise with sentinel values instead.
//   - ctx.event.subscribe({types}) delivers nothing in the Effect form on
//     server 2.6.4: subscribe unfiltered, filter with Stream.filter.
//   - Message shape drift: 2.6.x uses type/content, newer builds role/parts.

import { Plugin } from "@opencode/plugin/effect"
import { Effect, Schema, Stream } from "effect"
import { execFile, spawn } from "node:child_process"
import {
  appendFileSync,
  closeSync,
  openSync,
  readFileSync,
  statSync,
  unlinkSync,
} from "node:fs"
import { homedir } from "node:os"
import { promisify } from "node:util"

const run = promisify(execFile)

// ---------------------------------------------------------------------------
// CONFIG
// ---------------------------------------------------------------------------

const HOME = homedir()
const BASE_DIR = `${HOME}/.local/share/agent-speak`
const DEBUG_LOG = `${BASE_DIR}/debug.log`
const SETTINGS_FILE = `${HOME}/.config/agent-speak/settings.json`
const CLI = `${HOME}/.local/bin/agent-speak`

// The server may be launched by the desktop app without a shell PATH; make
// sure Homebrew tools (and the CLI's venv python) resolve.
const ENV = {
  ...process.env,
  PATH: `/opt/homebrew/bin:/usr/local/bin:${process.env.PATH ?? "/usr/bin:/bin"}`,
}

const LIMITS = {
  /** Turn-end events older than this are never spoken (durable-event replay guard). */
  staleEventMs: 30_000,
  /** Upper bound on the spoken summary, in characters. */
  maxSummaryChars: 240,
  /** Longest text accepted by the speak tool, in characters. */
  maxToolTextChars: 2000,
  /** History entries retained in the dedupe map before it resets. */
  dedupeCapacity: 500,
  /** debug.log is deleted once it exceeds this many bytes (checked at load). */
  logTrimBytes: 1_000_000,
  /** Blocking speak-tool timeout, in ms. */
  cliTimeoutMs: 120_000,
  /** Delay before the supervisor re-subscribes after a consumer exit. */
  resubscribeBaseMs: 1_000,
  resubscribeMaxMs: 30_000,
  /** A consumer that ran longer than this resets the re-subscribe backoff. */
  healthyRunMs: 60_000,
  /** Supervisor poll resolution while waiting for a consumer to exit. */
  pollMs: 1_000,
}

/** Loose shapes for host payloads that drift across OpenCode versions. */
interface TurnEndEvent {
  type?: string
  created?: number
  sessionID?: string
  data?: { sessionID?: string; properties?: { sessionID?: string } }
  properties?: { sessionID?: string }
}

interface ContentBlock {
  type?: string
  text?: string
}

interface HostMessage {
  id?: string
  /** 2.6.x discriminator; newer builds use `role`. */
  type?: string
  role?: string
  content?: ContentBlock[]
  parts?: ContentBlock[]
  info?: {
    id?: string
    type?: string
    role?: string
    content?: ContentBlock[]
    parts?: ContentBlock[]
  }
}

// ---------------------------------------------------------------------------
// LOGGING
// ---------------------------------------------------------------------------

// Chatter is gated by settings.debug; failures and operational markers
// (turn end / auto-spoke / spawn failures) always land in the file.
const dbgState = { on: false }

function dbgLine(...parts: unknown[]) {
  try {
    appendFileSync(
      DEBUG_LOG,
      `${new Date().toISOString()} ${parts.map((p) => (typeof p === "string" ? p : JSON.stringify(p))).join(" ")}\n`,
    )
  } catch {
    // debug logging must never break the plugin
  }
}

function dbg(...parts: unknown[]) {
  if (!dbgState.on) return
  dbgLine(...parts)
}

/** Keep the debug file from growing without bound. */
function trimDebugLog(maxBytes = LIMITS.logTrimBytes) {
  try {
    if (statSync(DEBUG_LOG).size > maxBytes) unlinkSync(DEBUG_LOG)
  } catch {
    // missing file is fine
  }
}

// ---------------------------------------------------------------------------
// SETTINGS
// ---------------------------------------------------------------------------

export interface Settings {
  enabled: boolean
  maxChars: number
  speed: number
  voice?: string
  debug?: boolean
}

const DEFAULTS: Settings = { enabled: true, maxChars: LIMITS.maxSummaryChars, speed: 1.0, debug: false }

export function loadSettings(extra?: Partial<Settings>): Settings {
  let file: Partial<Settings> = {}
  try {
    file = JSON.parse(readFileSync(SETTINGS_FILE, "utf8"))
  } catch {
    // no settings file yet — defaults apply
  }
  return { ...DEFAULTS, ...extra, ...file }
}

// ---------------------------------------------------------------------------
// SUMMARIZER
// ---------------------------------------------------------------------------

/** Reduce an assistant message to something worth saying out loud.
 * Pure function; exported for tests. Returns null when there is nothing
 * speak-worthy (pure-code turns, too-short remnants). */
export function speakable(text: string, maxChars: number): string | null {
  let t = text
  t = t.replace(/```[\s\S]*?```/g, " ") // fenced code blocks
  t = t.replace(/`([^`]*)`/g, "$1") // inline code -> keep content
  t = t.replace(/!\[[^\]]*\]\([^)]*\)/g, " ") // images
  t = t.replace(/\[([^\]]*)\]\(([^)]*)\)/g, "$1") // links -> text
  t = t.replace(/https?:\/\/\S+/g, " ") // bare urls
  t = t.replace(/^[ \t]*[-*+]\s+/gm, " ") // list bullets
  t = t.replace(/^[ \t]*\d+\.\s+/gm, " ") // numbered lists
  t = t.replace(/[#>*_~|]+/g, " ") // stray markdown symbols
  t = t.replace(/\s+/g, " ").trim()
  if (t.length < 8) return null
  if (t.length <= maxChars) return t
  // Prefer ending on a sentence boundary; fall back to a word boundary.
  const slice = t.slice(0, maxChars + 1)
  const sentence = Math.max(
    slice.lastIndexOf(". "),
    slice.lastIndexOf("! "),
    slice.lastIndexOf("? "),
  )
  if (sentence >= maxChars * 0.4) return t.slice(0, sentence + 1)
  const word = slice.lastIndexOf(" ")
  return t.slice(0, word > 0 ? word : maxChars)
}

/** Fire-and-forget a CLI invocation; stderr lands in the debug file and a
 * spawn failure is handled instead of escaping as an uncaught exception. */
function spawnSpeak(args: string[]) {
  const errFd = openSync(DEBUG_LOG, "a")
  const child = spawn(CLI, args, {
    env: ENV,
    detached: true,
    stdio: ["ignore", "ignore", errFd],
  })
  child.on("error", (err) => dbgLine("spawn failed:", String(err)))
  child.unref()
  // The child holds its own dup of the fd; the parent's copy must be closed
  // or every spoken message leaks one for the server's lifetime.
  try {
    closeSync(errFd)
  } catch {
    // already closed
  }
}

// ---------------------------------------------------------------------------
// TOOLS
// ---------------------------------------------------------------------------

const SpeakInput = Schema.Struct({
  text: Schema.String,
  voice: Schema.optional(Schema.String),
  speed: Schema.optional(Schema.Number),
  interrupt: Schema.optional(Schema.Boolean),
  wait: Schema.optional(Schema.Boolean),
})

const HushInput = Schema.Struct({})

function registerTools(ctx: Parameters<Parameters<typeof Plugin.define>[0]["effect"]>[0]) {
  return ctx.tool.transform((editor) => {
    editor.add({
      name: "speak",
      description:
        "Speak a short message out loud on the user's Mac with a natural, fully local voice (offline). " +
        "Note: a turn-end summary is spoken automatically, so you only need this for messages " +
        "beyond that summary — e.g. the user asked to be told or reminded about something specific. " +
        "Keep it short and speak-worthy (1-3 sentences; no code, no lists, no secrets).",
      input: SpeakInput,
      options: { codemode: true },
      execute: (input, context) =>
        Effect.gen(function* () {
          const args = [String(input.text).slice(0, LIMITS.maxToolTextChars)]
          if (input.voice) args.push("--voice", input.voice)
          if (input.speed) args.push("--speed", String(input.speed))
          if (input.interrupt) args.push("--interrupt")

          if (input.wait === false) {
            yield* Effect.sync(() => spawnSpeak(args))
            return { content: "Speaking in the background." }
          }
          yield* Effect.tryPromise({
            try: (signal) =>
              run(CLI, args, {
                env: ENV,
                signal,
                timeout: LIMITS.cliTimeoutMs,
              }),
            catch: (err) =>
              new Error(`agent-speak failed: ${err instanceof Error ? err.message : String(err)}`),
          })
          return { content: `Spoke aloud: "${input.text.slice(0, 120)}"` }
        }),
    })

    editor.add({
      name: "hush",
      description: "Stop any speech currently playing on the user's Mac.",
      input: HushInput,
      options: { codemode: true },
      execute: () =>
        Effect.tryPromise({
          try: () => run(CLI, ["--stop"], { env: ENV, timeout: 10_000 }),
          catch: (err) => new Error(`hush failed: ${err instanceof Error ? err.message : String(err)}`),
        }).pipe(Effect.map(() => ({ content: "Stopped." }))),
    })
  })
}

// ---------------------------------------------------------------------------
// PLUGIN: tools + auto-speak supervision
// ---------------------------------------------------------------------------

export default Plugin.define({
  id: "agent-speak",
  effect: (ctx) =>
    Effect.gen(function* () {
      trimDebugLog()
      const initial = loadSettings(ctx.options as Partial<Settings>)
      dbgState.on = initial.debug === true
      dbg("effect setup ran; opencode", ctx.app?.version)
      dbgLine("effect plugin loaded; debug:", dbgState.on)

      yield* registerTools(ctx)

      // --- AUTO-SPEAK ------------------------------------------------------
      const lastSpoken = new Map<string, string>()

      // The host's Effect (v4) does not export catchAllCause, so no recovery
      // combinator is assumed. Fallible ctx effects run to promises
      // (runPromise) and bridge through tryPromise with a sentinel-value
      // catch: the resulting effect cannot fail, so a consumer fiber can
      // never be killed by a bad session, and the gen unwraps the sentinel
      // with a fallback.
      const attemptP = <A>(effect: Effect.Effect<A, unknown>, fallback: A) =>
        Effect.tryPromise({
          try: () =>
            (Effect as any).runPromise(effect).then(
              (r: any) => ({ ok: true as const, r }),
            ),
          catch: (err: unknown) => {
            dbgLine("ctx call failed:", String(err).slice(0, 150))
            return { ok: false as const }
          },
        }).pipe(Effect.map((res) => (res.ok ? res.r : fallback)))

      if (typeof (Effect as any).runPromise !== "function") {
        dbgLine("Effect.runPromise missing — auto-speak cannot run safely")
      }

      const lastAssistantText = (sessionID: string) =>
        attemptP(
          Effect.gen(function* () {
            const result: any = yield* ctx.session.context({ sessionID })
            const list: HostMessage[] = Array.isArray(result)
              ? result
              : (result?.data ?? result?.messages ?? [])
            for (let i = list.length - 1; i >= 0; i--) {
              const m: HostMessage = list[i]
              // This server stores `type` + `content` blocks; other builds use `role` + `parts`.
              const kind = m.type ?? m.role ?? m.info?.type ?? m.info?.role
              if (kind !== "assistant") continue
              const blocks = m.content ?? m.parts ?? m.info?.content ?? m.info?.parts ?? []
              const text = blocks
                .filter((b) => b?.type === "text" && typeof b?.text === "string")
                .map((b) => b.text!)
                .join("\n")
              if (text.trim()) return { id: String(m.id ?? i), text }
            }
            return null
          }),
          null,
        )

      const ownsSession = (sessionID: string) =>
        attemptP(
          Effect.gen(function* () {
            const page: any = yield* ctx.session.list({
              directory: ctx.location.directory,
              limit: 50,
            })
            const arr: HostMessage[] = Array.isArray(page)
              ? page
              : (page?.data ?? page?.sessions ?? [])
            return arr.some((s: any) => s?.id === sessionID || s?.info?.id === sessionID)
          }),
          false,
        )

      const handleTurnEnd = (event: TurnEndEvent) =>
        Effect.gen(function* () {
          const settings = loadSettings(ctx.options as Partial<Settings>)
          dbgState.on = settings.debug === true

          const sessionID: unknown =
            event.sessionID ?? event.data?.sessionID ?? event.data?.properties?.sessionID
          dbgLine("turn end:", event.type, "sessionID:", String(sessionID))
          // Durable events can replay with old timestamps; never speak stale ones.
          if (typeof event.created === "number" && Date.now() - event.created > LIMITS.staleEventMs) {
            dbg("stale turn-end event, skipping")
            return
          }
          if (typeof sessionID !== "string" || !sessionID) {
            dbg("turn end without sessionID, skipping")
            return
          }
          // Exactly one plugin instance (per location) may speak: the one
          // whose location lists this session.
          const owns = yield* ownsSession(sessionID)
          if (!owns) {
            dbg("session not in this location, skipping", ctx.location.directory)
            return
          }
          if (!settings.enabled) return

          const found = yield* lastAssistantText(sessionID)
          dbg("last assistant text:", found ? found.text.slice(0, 120) : "none")
          if (!found) return
          if (lastSpoken.get(sessionID) === found.id) return
          if (lastSpoken.size > LIMITS.dedupeCapacity) lastSpoken.clear()
          lastSpoken.set(sessionID, found.id)

          const text = speakable(found.text, settings.maxChars)
          dbg("speakable:", text ?? "null")
          if (!text) return

          const args = [text]
          if (settings.voice) args.push("--voice", settings.voice)
          if (settings.speed && settings.speed !== 1)
            args.push("--speed", String(settings.speed))
          yield* Effect.sync(() => spawnSpeak(args))
          dbgLine("auto-spoke for session", sessionID)
        })

      // --- SUPERVISION -----------------------------------------------------
      // The plugin scope owns these fibers: reload/unload interrupts them.
      // No recovery combinator is assumed; per-element effects are guaranteed
      // non-failing, and the supervisor re-subscribes if the consumer ever
      // exits for any reason (with exponential backoff capped at 30s).
      dbgLine("subscribing to turn-end events")
      const seenTypes = new Set<string>()

      const consumer = ctx.event
        .subscribe() // no types filter: the Effect form's filter is broken on 2.6.4
        .pipe(
          Stream.tap((event: TurnEndEvent) => {
            const t = event?.type
            if (t && !seenTypes.has(t)) {
              seenTypes.add(t)
              dbg("event:", t)
            }
            return Effect.void
          }),
          Stream.filter(
            (event: TurnEndEvent) =>
              event?.type === "session.execution.succeeded" ||
              event?.type === "session.execution.failed",
          ),
          Stream.runForEach((event) => handleTurnEnd(event)),
        )

      const supervise = Effect.gen(function* () {
        let restarts = 0
        while (true) {
          const done = { exited: false }
          const startedAt = Date.now()
          yield* consumer.pipe(
            Effect.onExit((exit) =>
              Effect.sync(() => {
                done.exited = true
                const text = String(exit).slice(0, 400)
                // Reload interrupts are routine; only real failures stay loud.
                if (text.startsWith("Failure(Cause([Interrupt")))
                  dbg("consumer exit:", text)
                else dbgLine("consumer exit:", text)
              }),
            ),
            Effect.forkScoped,
            Effect.asVoid,
          )
          // Wait until the consumer exits (poll; resolution is plenty).
          yield* Effect.tryPromise({
            try: () =>
              new Promise<void>((resolve) => {
                const iv = setInterval(() => {
                  if (done.exited) {
                    clearInterval(iv)
                    resolve()
                  }
                }, LIMITS.pollMs)
              }),
            catch: () => undefined,
          })
          // A long-lived consumer means the pipeline works; short-lived ones
          // back off so a permanent failure cannot spam re-subscriptions.
          restarts = Date.now() - startedAt > LIMITS.healthyRunMs ? 0 : restarts + 1
          const delay = Math.min(
            LIMITS.resubscribeBaseMs * 2 ** restarts,
            LIMITS.resubscribeMaxMs,
          )
          dbg("consumer ended; re-subscribing in", `${delay}ms`)
          yield* Effect.tryPromise({
            try: () => new Promise((resolve) => setTimeout(resolve, delay)),
            catch: () => undefined,
          })
        }
      })

      yield* supervise.pipe(
        Effect.onExit((exit) =>
          Effect.sync(() =>
            dbgLine("supervisor exit:", String(exit).slice(0, 400)),
          ),
        ),
        Effect.forkScoped,
        Effect.asVoid,
      )
      dbgLine("event consumer forked")
    }),
})
