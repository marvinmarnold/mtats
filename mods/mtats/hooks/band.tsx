// SPDX-License-Identifier: MIT
// The mtats lines under the prompt: the general line in the status line's place, the sessions in the hint
// line's.
// It makes no network request. It reads what Claude Code tells a mod, Claude Code's files on each session and its
// list of installed plugins, the process list, its own manifest, ~/.config/mtats/agent.json if there is one, and
// the files in the mtats agents folder. It runs four programs: /bin/ps to see what a session's commands are doing,
// /bin/sh to write its two kinds of file there and to remove live counts a day old, /bin/rm to remove day files
// older than 31 days, and /usr/bin/open (on Linux xdg-open) on a click, with the link of a session. On a press it also writes the
// clipboard (Copy card) or puts /rename into an empty prompt box.
import { atom, read, update } from 'claude-code'
import type { AgentInfo, EngineInterface, Register } from 'claude-code'

import type { Board, Helper, Moving, Note, Session, Snap, Tally } from '../types'
import { BOARD_DAYS, boardOf, cardOf, columns as cols, cut, pad, dayName, daysBefore, grouped, percentOfWritten, scoreFrom, short, tally, type Score } from './score'
import { drawBoard, PANE, type Copied } from './board'
import * as Goals from './goal'
import { beatOf, isMoving, percentOf, processesOf, RUNNING_CPU, since as ago, steady, commandOf, tokensText, toward, unread, learn, forget, WORTH_ASKING, type Beat, type Command, type Known, type Processes } from './live'
import { TABS, tabOf, text, titleFor, titleOf, type Own } from './name'
import { isNewer, newerThanRunning, VERSION } from './version'

const EMPTY: Snap = { now: 0, id: '', top: '', helpers: [], tasks: 0, sessions: null, note: null }
const snap = atom({ plugin: 'mtats', key: 'snap' } as const, EMPTY)
const isOpen = atom({ plugin: 'mtats', key: 'isOpen' } as const, false)
const doing = atom({ plugin: 'mtats', key: 'doing' } as const, '' as '' | 'busy' | 'waiting' | 'idle')
// Turns over while the week's number glows.
const glowing = atom({ plugin: 'mtats', key: 'glowing' } as const, false)
const label = atom({ plugin: 'mtats', key: 'label' } as const, '')
const isQuietOpen = atom({ plugin: 'mtats', key: 'isQuietOpen' } as const, false)
// The first row shown of a list that does not fit: no wheel reaches the lines under the prompt, so a button moves it.
const from = atom({ plugin: 'mtats', key: 'from' } as const, 0)
// The score as the general line prints it: on its way up to the day's, and by how much it just rose.
const score = atom({ plugin: 'mtats', key: 'score' } as const, { shown: 0, gain: 0, wrote: 0 } as { shown: number; gain: number; wrote?: number })
// The score pane's numbers, worked out only while it is open.
const board = atom({ plugin: 'mtats', key: 'board' } as const, null as { view: Board; copied: Copied } | null)
// What moves, as drawn: `shown` is each moving number on its way up to the measured one.
const moving = atom({ plugin: 'mtats', key: 'moving' } as const,
  { now: 0, beat: 0, others: {}, helpers: {}, cpu: {}, shown: {}, states: {}, commands: {}, notes: {} } as Moving)
// A rise is rolled up over 15 steps, and the gain stays beside it until the 50th.
const STEP_MS = 200
const ROLL_STEPS = 15
const GAIN_STEPS = 50

const MODES: Record<string, string> = {
  default: 'manual mode', plan: 'plan mode', acceptEdits: 'accept edits',
  bypassPermissions: 'bypass permissions', auto: 'auto mode', dontAsk: "don't ask",
}
// What Claude Code draws at the left of the hint line in each mode, outside the part a mod may draw. Our lines
// start that far to the left and cover it, as the general line already names the mode. No click reaches them there,
// so what can be clicked starts at the right of it: the short columns come first, then the name.
const LABELS: Record<string, string> = {
  default: '⏸ manual mode on · ', plan: '⏸ plan mode on · ', acceptEdits: '⏵⏵ accept edits on · ',
  bypassPermissions: '⏵⏵ bypass permissions on · ', auto: '⏵⏵ auto mode on · ', dontAsk: "⏵⏵ don't ask on · ",
}
// Only for a list from an older helper, which carries no words.
const WORDS = ['needs you', 'working', 'running', 'at its prompt']
const TOOLS: Record<string, string> = { codex: 'Codex', antigravity: 'Antigravity' }
const MAX_HELPERS = 5

// What the status line and the hint line said: render hooks may not write state.
let status = ''
let tasks = 0
// The disk is looked at for a newer mod this often.
const LOOK_MS = 5 * 60_000
let installed: { at: number; newer?: string } = { at: -LOOK_MS }
// When this session last stopped, as far as this load of the mod has seen.
let ended = 0
// The day file as last read, so that it is read again only when it changes.
let counted: { day: string; sig: string; tally: Tally | null } & Score = { day: '', sig: '', tally: null, total: 0, sessions: {} }
// Looks at today's file again.
let recount = async () => {}
let isScoreOpen = false
// The older day files, added up, as listed for the day `today`.
let older: { today: string; days: Record<string, Tally>; hasFile: boolean; hasOlder: boolean } | null = null
// An older file larger than this is left out.
const OLDER_MAX = 4 * 1024 * 1024
// A day file older than this is removed, here and by the app (DailySummary.swift).
export const KEPT_DAYS = 31
// The day the old files were last looked for.
let cleaned = ''
let stopRoll: (() => void) | undefined
// The turn this session is in: its helpers' requests are counted with its own.
let mine = { turn: '', out: 0, moved: 0, isHeard: false, isDirty: true, isFirst: true }
// The same for each helper, by its id.
let agents = new Map<string, Beat & { isHeard: boolean }>()
let others: Record<string, Beat | null> = {}
let cpu: Record<string, number> = {}
// Claude Code's own word on each session (idle, busy, a command still running), and the commands `ps` finds.
let states: Record<string, { status: string; since: number }> = {}
let commands: Record<string, Command> = {}
let noteFile: unknown = null
// The sessions nothing was asked in yet.
let news = new Set<string>()
let drawn = ''
// Each file as last read, by its path: one look at a folder says which of them changed.
let cache = new Map<string, { sig: string; value: unknown }>()
let house = ''
// Where Linux keeps such files: '' on a Mac, undefined until looked up.
let linuxData: string | undefined
// What `ps` has said of the command lines in the sessions' commands.
let known: Known = new Map()
let kinds: { at: number; names: Record<string, string> } = { at: 0, names: {} }
let processes: { at: number; all: Processes } | undefined
let listed_: Session[] = []
let isListOpen = false
let hasAllStates = false
// The numbers as last drawn, on their way up.
let climbed: Record<string, number> = {}
// Starts the fast clock, which runs only while there is something to write or the list is open.
let wake = () => {}
// Runs only while the week's number glows.
let hot: { cancel: () => void } | undefined
let fast: { cancel: () => void } | undefined
let painted = ''
let lastBeat = 0
// Whether this session can be closed, as its own line says it, and since when: the app reads it from the live file.
let closing: { verdict: string; at: number } | undefined
// The file is written again this often while nothing changes: an old top-level `at` is a dead session's.
const FRESH_MS = 60_000
let wroteAt = 0

const LIVE_MS = 500
// Two greens, turn about: the pulse of what moves.
const GLOW = ['#2fbf4f', '#8dff9f']
// Written whole beside its place and moved there, so that no reader sees half. Files a day old are of ended sessions.
const PUBLISH = 'umask 077; mkdir -p "$1" && cat > "$1/.$2.$$" && mv -f "$1/.$2.$$" "$1/$2" && { [ -z "$3" ] || find "$1" -type f -mtime +1 -delete; }'

// One meaning a colour, as in the app: red is bypass or a limit almost gone, orange a limit on its way, yellow
// somebody waiting for you, green at work. Only yellow and a red limit are bold. The theme has no orange.
const ORANGE = '#d9730d'
type Part = { text: string; color?: string; bold?: boolean; dim?: boolean }
const level = (percent: number): Omit<Part, 'text'> =>
  percent >= 90 ? { color: 'error', bold: true } : percent >= 75 ? { color: ORANGE } : {}

// The week is judged by its pace: how many points its use is from the share of the week gone by, as both are printed.
// Gray is on track, blue has room to spare, yellow is ahead, and a red that glows is far ahead. A week used up is never
// gray. Without a reset time nothing is said.
const WEEK_MINUTES = 7 * 1440
const ON_TRACK = 5
const FAR_AHEAD = 20
const BLUE = '#2f9bff'
const HOT = ['#ff3b30', '#ff9d94']
const GLOW_MS = 1000
type Pace = 'none' | 'on' | 'under' | 'ahead' | 'far'
const weekOf = (part: string, exact?: number) => {
  const [, percent, rest = '', d = 0, h = 0, m = 0] =
    /^(?:Claude )?week (\d+)%( resets (?:(\d+)d)?(?:(\d+)h)?(?:(\d+)m)?)?$/.exec(part) ?? []
  if (!percent) return
  const left = exact ?? Number(d) * 1440 + Number(h) * 60 + Number(m)
  const track = Math.round((Math.max(WEEK_MINUTES - left, 0) * 100) / WEEK_MINUTES)
  const ahead = Number(percent) - track
  const pace: Pace = left <= 0 ? 'none' : ahead >= FAR_AHEAD ? 'far' : ahead > ON_TRACK || Number(percent) >= 100 ? 'ahead'
    : ahead < -ON_TRACK ? 'under' : 'on'
  return { parts: [`week ${percent}%` + (left > 0 ? ` / ${track}%` : ''), ...(rest ? [rest.trim()] : [])], pace }
}
const paceLook = (pace: Pace, isBright: boolean): Omit<Part, 'text'> =>
  pace === 'far' ? { color: HOT[Number(isBright)], bold: true } : pace === 'ahead' ? { color: 'warning' }
    : pace === 'under' ? { color: BLUE } : pace === 'on' ? { dim: true } : {}
// Minutes until the week resets, from the exact time. One that has passed is of another week: then the status line's
// own words count.
const leftOf = (resetsAt: number | undefined, now: number) => {
  const left = resetsAt ? (resetsAt * 1000 - now) / 60_000 : 0
  return left > 0 ? left : undefined
}

const plain = (s: string) => s.replace(/\x1b\]8;[^\x1b]*\x1b\\|\x1b\[[0-9;]*m/g, '')
const firstLine = (s: string) => plain(s).split('\n')[0] ?? ''
const isOurs = (line: string) =>
  /(^| \| )(context \d+%|5h \d+%|(Claude )?week \d+%)|^All sessions: \d|^This session.*helpers? running/.test(line)

const modelName = (id?: string) => {
  const found = /(opus|sonnet|haiku|fable)-(\d+)(?:-(\d{1,2}))?(?!\d)/.exec(id ?? '')
  if (!found) return id ?? '-'
  const [, family = '', major, minor] = found
  return family[0]!.toUpperCase() + family.slice(1) + ' ' + major + (minor ? '.' + minor : '')
}

const kindName = (type: string, own: Record<string, string>) => {
  if (own[type]) return own[type]!
  if (type === 'general-purpose' || type === 'claude') return 'general'
  return type.slice(type.lastIndexOf(':') + 1)
}

const age = (ms: number) => {
  const m = Math.floor(ms / 60000)
  if (m < 60) return Math.max(m, 1) + 'm'
  return m < 1440 ? Math.floor(m / 60) + 'h' : Math.floor(m / 1440) + 'd'
}
const count = (n: number) => (n >= 1000 ? Math.round(n / 1000) + 'k' : n > 0 ? String(n) : '-')

// Whole columns go, the one with the highest `drop` first; only then is a name cut. No row's words are wider than
// `width`, which the 2 spaces after the last column come on top of: a row that wraps takes a line nobody counted.
type Column = { drop?: number; name?: true; cells: string[] }
// A name is counted as no wider than this when columns are dropped, and then takes what room there is.
const NAME = 20
// A column mostly blank gives way to a name up to this long.
const WHOLE = 48
const table = (columns: Column[], width: number) => {
  let kept = columns.filter(c => c.name || c.drop === undefined || c.cells.some(Boolean))
  const wide = (c: Column) => Math.max(...c.cells.map(cols))
  const held = (c: Column) => (c.name ? Math.min(wide(c), NAME) : wide(c))
  const total = () => kept.reduce((n, c) => n + held(c) + 2, -2)
  for (const drop of [3, 2, 1]) if (total() > width) kept = kept.filter(c => c.drop !== drop)
  const isSparse = (c: Column) => c.drop !== undefined && c.cells.filter(Boolean).length * 2 < c.cells.length
  for (const c of [...kept].reverse()) {
    const name = kept.find(k => k.name)
    if (name && isSparse(c) && total() - held(name) + Math.min(wide(name), WHOLE) > width) kept = kept.filter(k => k !== c)
  }
  const sizes = kept.map(wide)
  const at = kept.findIndex(c => c.name)
  if (at >= 0) sizes[at] = Math.max(8, Math.min(sizes[at]!, width - (total() - held(kept[at]!))))
  // Still too wide, with every column gone that may go: the widest gives up a column at a time.
  for (let over = sizes.reduce((n, w) => n + w + 2, -2) - width; over > 0; over--) sizes[sizes.indexOf(Math.max(...sizes))]!--
  return (kept[0]?.cells ?? []).map((_, row) =>
    kept.map((c, i) => pad(cut(c.cells[row]!, sizes[i]!), sizes[i]!) + '  '))
}

// Reset times go first, then the pace, 5h, effort and the score; never mode, context or week.
export const topLine = (line: string, mode: string, width: number, tasks = 0, score?: number, gain = 0, weekLeft?: number, isBright = false, wrote = 0, name = ''): Part[] => {
  // The session's name comes first and keeps its room: what else would not fit beside it is shortened.
  let title = name && width >= 50 ? cut(name, Math.min(48, Math.floor(width / 3))) : ''
  const room = width - (title ? cols(title) + 3 : 0)
  let parts = isOurs(line) ? line.split(' | ').map(p => p.replace('Claude week', 'week')) : []
  parts = parts.filter(p => !/^(All sessions|This session)/.test(p))
  const label = MODES[mode] ?? mode
  const at = parts[0] && !/^(context|5h|week) /.test(parts[0]) ? 1 : 0
  parts.splice(at, 0, label, ...(tasks > 0 ? [`${tasks} background task${tasks === 1 ? '' : 's'}`] : []))
  let pace: Pace = 'none'
  parts = parts.flatMap(p => {
    const week = weekOf(p, weekLeft)
    if (week) pace = week.pace
    return week?.parts ?? [p]
  })
  const fits = () => parts.join(' · ').length <= room
  const shorten = () => {
    if (!fits()) parts = parts.filter(p => !p.startsWith('resets ')).map(p => p.replace(/ (resets )?\d+[dhm]\w*$/, ''))
    if (!fits()) parts = parts.map(p => p.replace(/^(week \d+%) \/ .*$/, '$1'))
    if (!fits()) parts = parts.filter(p => !p.startsWith('5h '))
    if (!fits() && at === 1) parts[0] = parts[0]!.replace(/ (low|medium|high|xhigh|max)$/, '')
  }
  const mark = score === undefined ? '' : `score ${grouped(score)}`
  const without = parts
  if (mark) parts = [...parts, mark]
  shorten()
  if (mark && !fits()) {
    parts = without
    shorten()
  }
  const rise = mark && gain > 0 && parts.includes(mark) ? ` +${grouped(gain)}` : ''
  const showRise = rise !== '' && parts.join(' · ').length + rise.length <= room
  // Why it rose that much, for as long as the gain stands; the first to go when narrow.
  const why = showRise && wrote > 0 ? ` wrote ${short(wrote)}, ${percentOfWritten(gain, wrote)}% counted` : ''
  const showWhy = why !== '' && parts.join(' · ').length + rise.length + why.length <= room
  // Where the rest cannot get short enough, the name gives up the room, and goes when too little is left.
  const free = width - parts.join(' · ').length - (showRise ? rise.length : 0) - (showWhy ? why.length : 0) - 3
  if (title && cols(title) > free) title = free >= 10 ? cut(name, free) : ''
  const head: Part[] = title ? [{ text: title, bold: true }, { text: ' · ', dim: true }] : []
  return head.concat(parts.flatMap((p, i): Part[] => {
    const lead: Part[] = i ? [{ text: ' · ', dim: true }] : []
    if (i === at) return [...lead, { text: p, color: mode === 'bypassPermissions' ? 'error' : undefined }]
    if (p === mark) return [...lead, { text: p, bold: true }, ...(showRise ? [{ text: rise, color: 'success' }] : []), ...(showWhy ? [{ text: why, dim: true }] : [])]
    if (p.startsWith('resets ')) return [...lead, { text: p, dim: true }]
    const [, weekUsed, track = ''] = /^week (\d+%)(.*)$/.exec(p) ?? []
    if (weekUsed) return [...lead, { text: 'week ', dim: true }, { text: weekUsed, ...paceLook(pace, isBright) }, { text: track, dim: true }]
    const [, used, percent, rest = ''] = /^(.*?(\d+)%)(.*)$/.exec(p) ?? []
    if (!used) return [...lead, { text: p }]
    return [...lead, { text: used, ...level(Number(percent)) }, { text: rest, dim: true }]
  }))
}

// What each turn cost, for the app's daily summary: one line of JSON for each turn, helpers included, appended
// to the day's file. Only counts, the model, the project's folder name, the helper's type and whether the turn
// made a commit; nothing of what was said.
// One `>>` of one short line: sessions that write at the same moment do not overwrite each other.
const APPEND = 'umask 077; mkdir -p "$1" && cat >> "$1/$2"'

const two = (n: number) => String(n).padStart(2, '0')

// A commit is known by git's own summary line, so one that failed or went to the background counts nothing,
// and a pipe or a later command that fails hides nothing. A quiet commit (-q) prints none and is missed.
const COMMITS = /\bgit(?:\s+-[cC]\s+\S+)*\s+commit(?![\w-])/
const COMMITTED = /^\[(?:detached HEAD|[^\]\s]+)(?: \(root-commit\))? [0-9a-f]{7,40}\] /m
// The loops, '' for the main one, that committed since their last line.
const committed = new Set<string>()

// A helper's type as the list of agents has it. The main loop has none there, only what its launcher set. Nothing
// where it cannot be told, and only a plain name, never a path or a sentence.
async function kindOf($: EngineInterface, agent: string | undefined): Promise<string | undefined> {
  try {
    const type = agent ? (await $.agent.list()).find(a => a.id === agent)?.type : await $.env.get('MTATS_AGENT_TYPE')
    return type && /^[\w:-]{1,40}$/.test(type) ? type : undefined
  } catch {
    return undefined
  }
}

// The helper decides the group, the order and the words of each session; here they are only printed.
const groupOf = (a: Session) => a.group ?? (a.live ? Math.min(a.state, 2) : 3)
const saysOf = (a: Session, now: number) => {
  const says = a.says ?? (a.live ? WORDS[a.state] ?? '-' : 'stopped')
  return a.replied ? `${says} ${age(now - a.replied * 1000)} ago` : says
}

// May this tab be closed? Red: something in it would stop. Yellow: nothing would stop, but something is still open and
// easy to lose sight of. Green: neither, and only a note written after the last reply can say so. Any doubt is not green.
export type Verdict = { text: string; why: string; color?: string }
export const canClose = (doing: string, helpers: number, tasks: number, note: Note | null, held = 0): Verdict => {
  const keep = (why: string) => ({ text: 'Keep open', why, color: 'error' })
  if (doing === 'waiting') return keep('waiting for your answer, reply to it')
  if (helpers > 0) return keep(`${helpers} helper${helpers === 1 ? '' : 's'} at work, let ${helpers === 1 ? 'it' : 'them'} finish`)
  if (doing === 'busy') return keep('in a turn, let it finish')
  if (held > 0) return keep(`${held} finished helper${held === 1 ? ' has a job' : 's have jobs'} running, leave it`)
  if (tasks > 0) return keep(`${tasks} background task${tasks === 1 ? '' : 's'} running, leave it`)
  if (note?.state === 'watching') return keep('timer, ' + note.words + ', it comes back by itself')
  if (note?.state === 'waiting') return keep('waiting for ' + note.words)
  if (note?.state === 'open') return { text: 'Can be closed', why: 'still open: ' + note.words, color: 'warning' }
  if (note?.state === 'done') return { text: 'Safe to close', why: '', color: 'success' }
  if (note?.state === 'checking') return { text: 'Checking if it can be closed', why: '' }
  return { text: 'Look before closing', why: 'timers and questions not checked', color: 'warning' }
}

// This session's own. Until this load of the mod has seen it change, the list says what it does.
const ownVerdict = (doing: string, own: Session | undefined, helpers: Helper[], note: Note | null) => {
  const now = doing || (own && groupOf(own) < 2 ? (groupOf(own) ? 'busy' : 'waiting') : 'idle')
  const atWork = helpers.filter(a => !a.held).length
  return canClose(now, atWork, Math.max(0, tasks - atWork), note, helpers.length - atWork)
}

// The note for the reply on screen. One written for an earlier reply says nothing about this one.
const CHECK_MS = 10 * 60_000
export const noteFor = (file: any, id: string, replied: number | undefined, ended: number, now: number): Note | null => {
  if (typeof file?.at !== 'number' || now - file.at * 1000 > 30 * 60_000) return null
  const n = file.sessions?.[id]
  // Seen stopping by this load of the mod, or else as the list says, which can be some seconds behind.
  const isOurs = n && (ended ? n.since * 1000 >= ended - 3000 : replied && n.since === Math.floor(replied))
  if (isOurs) return { state: String(n.state), words: String(n.words ?? '').replace(/[\x00-\x1f\x7f]/g, ' ').slice(0, 90) }
  return now - Math.max(ended, (replied ?? 0) * 1000) < CHECK_MS ? { state: 'checking', words: '' } : null
}

// Nothing was ever asked in a new session, so there is nothing to lose.
const NEW: Note = { state: 'done', words: '' }
// From this Claude Code on, its file on a session says when that was last prompted: a slash command does not count,
// and /clear takes the time away. An older one may not say it, and then no session is called new.
const PROMPTS_SINCE = [2, 1, 358]
const saysPrompts = (version: unknown) => {
  const parts = (/^(\d+)\.(\d+)\.(\d+)/.exec(String(version)) ?? []).slice(1).map(Number)
  const i = PROMPTS_SINCE.findIndex((n, at) => parts[at] !== n)
  return i < 0 || parts[i]! > PROMPTS_SINCE[i]!
}
// Claude Code's own file on this session.
async function ownFile($: EngineInterface): Promise<Own | undefined> {
  await settle($)
  const folder = `${house}/.claude/sessions`
  const id = await $.session.id()
  for (const [file, sig] of (await listing($, folder)) ?? []) {
    if (!/^\d+\.json$/.test(file)) continue
    const own: any = await load($, `${folder}/${file}`, sig, JSON.parse)
    if (own?.sessionId === id) return own
  }
}

// The name on the line: the one a person gave the tab, else the session's title. Read when a prompt is sent or a
// reply ends, never on a timer. `current` is the title the tab's program has set now, by which the tab is found;
// `next` is one about to be set.
async function nameLine($: EngineInterface, current: string, next = current) {
  let shown = text(next)
  try {
    if (current && (await $.env.get('TERM_PROGRAM')) === 'ghostty') {
      const ran = await $.process.run(TABS, { timeoutMs: 2000 })
      if (ran.exitCode === 0) shown = tabOf(ran.stdout, text(current)) ?? shown
    }
  } catch {} // no osascript, as on Linux, or no answer: the title stands
  await update($, label, () => shown)
}

async function readNew($: EngineInterface) {
  const folder = `${house}/.claude/sessions`
  const files = await listing($, folder)
  if (files) prune(folder, files)
  const found = new Set<string>()
  // A session may have a second file, left by a process that was killed.
  const asked = new Set<string>()
  for (const [name, sig] of files ?? []) {
    if (!/^\d+\.json$/.test(name)) continue
    const own: any = await load($, `${folder}/${name}`, sig, JSON.parse)
    if (typeof own?.sessionId !== 'string') continue
    if (own.promptedAt != null || !saysPrompts(own.version)) asked.add(own.sessionId)
    else if (own.status === 'idle') found.add(own.sessionId)
  }
  news = new Set([...found].filter(id => !asked.has(id)))
  return files
}

const homely = (path: string) => (house && (path + '/').startsWith(house + '/') ? '~' + path.slice(house.length) : path)

const pointsText = (n = 0) => (n > 0 ? `${count(n)} pts` : '')

const agentsFolder = () => `${linuxData || `${house}/Library/Application Support`}/mtats/agents`

async function readGoal($: EngineInterface): Promise<Goals.Goal> {
  const path = `${agentsFolder()}/goal.json`
  return (await load($, path, await mark($, path), Goals.parseGoal)) ?? Goals.parseGoal('')
}

// Sessions of today's turns that no list holds any more, by project.
const endedToday = (today: Tally | null, listed: Session[] | null) => {
  const open = new Set((listed ?? []).filter(a => a.live).map(a => a.id))
  const gone: Record<string, number> = {}
  if (listed) for (const [id, s] of Object.entries(today?.sessions ?? {})) if (!open.has(id)) gone[s.p] = (Object.hasOwn(gone, s.p) ? gone[s.p]! : 0) + 1
  return gone
}

const membersOf = (sessions: Session[] | null) => (sessions ?? []).filter(a => a.live).map(a => ({
  folder: Goals.folderOf(a.cwd, house), name: a.name, waits: groupOf(a) === 0, working: groupOf(a) === 1,
}))

// A file tells Linux from a Mac, which has no /proc: no process is run for it.
async function settle($: EngineInterface) {
  house ||= (await $.env.get('HOME')) ?? ''
  if (linuxData !== undefined) return
  let found = ''
  try {
    if ((await $.fs.read('/proc/sys/kernel/ostype')).startsWith('Linux')) {
      const set = await $.env.get('XDG_DATA_HOME')
      // A relative path there counts as unset.
      found = set?.startsWith('/') ? set : `${house}/.local/share`
    }
  } catch {} // no such file: a Mac
  linuxData = found
}

// The files of a folder with a mark that changes when one does. One call, where reading each would be many.
async function listing($: EngineInterface, folder: string): Promise<Map<string, string> | undefined> {
  try {
    return new Map((await $.fs.list(folder)).map(f => [f.name, `${f.mtimeMs}:${f.size}`]))
  } catch (e) {
    // No folder is an empty one; any other failure says nothing.
    return String((e as Error)?.message).includes('ENOENT') ? new Map() : undefined
  }
}

// What was read from files that are gone is let go.
const prune = (folder: string, files: Map<string, string>) => {
  for (const path of cache.keys()) {
    if (path.startsWith(`${folder}/`) && !files.has(path.slice(folder.length + 1))) cache.delete(path)
  }
}

// The same mark for one file; '' where there is none, undefined where that could not be told.
async function mark($: EngineInterface, path: string): Promise<string | undefined> {
  try {
    const { mtimeMs, size } = await $.fs.stat(path)
    return `${mtimeMs}:${size}`
  } catch (e) {
    return String((e as Error)?.message).includes('ENOENT') ? '' : undefined
  }
}

// Read and made sense of again only when its mark changed.
async function load<T>($: EngineInterface, path: string, sig: string | undefined, parse: (text: string) => T): Promise<T | undefined> {
  if (!sig) return
  const was = cache.get(path)
  if (was?.sig === sig) return was.value as T
  try {
    const value = parse(await $.fs.read(path))
    cache.set(path, { sig, value })
    return value
  } catch {
    return // the next look tries again
  }
}

async function readOlder($: EngineInterface, today: string) {
  if (!today) return
  const folder = agentsFolder()
  const files = await listing($, folder)
  if (!files) return
  const days: Record<string, Tally> = {}
  let hasFile = false
  let hasOlder = false
  for (const [name, sig] of files) {
    const day = /^usage-(\d{4}-\d\d-\d\d)\.jsonl$/.exec(name)?.[1]
    if (!day) continue
    hasFile = true
    // Of any age or size: one day read or none, this is not the first.
    if (day < today) hasOlder = true
    if (day >= today || day < daysBefore(today, BOARD_DAYS - 1) || Number(sig.split(':')[1]) > OLDER_MAX) continue
    const found = await load($, `${folder}/${name}`, sig, tally)
    if (found) days[day] = found
  }
  older = { today, days, hasFile, hasOlder }
}

// Once a day at most. Only an ordinary file named exactly as a day file, judged by the date in its name.
async function clean($: EngineInterface, today: string) {
  if (!house || today === cleaned) return
  cleaned = today
  try {
    const folder = agentsFolder()
    const oldest = daysBefore(today, KEPT_DAYS)
    const gone = (await $.fs.list(folder)).filter(f => {
      const day = /^usage-(\d{4}-\d\d-\d\d)\.jsonl$/.exec(f.name)?.[1]
      return !!day && day < oldest && f.kind === 'file' && !f.isLink
    })
    if (gone.length) await $.process.run(['/bin/rm', '-f', '--', ...gone.map(f => `${folder}/${f.name}`)])
  } catch {} // no folder, or it cannot be looked at: tomorrow will do
}

async function showBoard($: EngineInterface) {
  const today = counted.day
  if (!isScoreOpen || !today) return
  const isRead = older?.today === today
  const list = (await read($, snap)).sessions
  const names = list && Object.fromEntries(list.map(a => [a.id, a.name]))
  const days = { ...(isRead ? older!.days : {}), ...(counted.tally ? { [today]: counted.tally } : {}) }
  const view = boardOf(days, today, names, { isRead, hasFile: !!counted.tally || !isRead || older!.hasFile, hasOlder: isRead && older!.hasOlder })
  if (JSON.stringify(view) === JSON.stringify((await read($, board))?.view)) return
  await update($, board, was => ({ view, copied: was?.copied ?? null }))
}

// Opening it reads; with it closed nothing more is read than for the line.
async function fillBoard($: EngineInterface) {
  await recount()
  await showBoard($)
  await readOlder($, counted.day)
  await showBoard($)
}

async function isUp($: EngineInterface) {
  try {
    return (await $.ui.panes()).some(p => p.id === PANE)
  } catch {
    return false
  }
}

async function closed($: EngineInterface) {
  isScoreOpen = false
  await update($, board, () => null)
}

async function toggleScore($: EngineInterface): Promise<string> {
  try {
    if (await isUp($)) {
      await $.ui.close({ id: PANE })
      await closed($)
      return 'The score pane is closed.'
    }
    const opened = await $.ui.open({ id: PANE, title: 'Token score', focus: true, closeOnEscape: true, rows: 34, columns: 64 })
    // Left waiting, the next ask would close a pane nobody saw.
    if (!opened.isPlaced) {
      await $.ui.close({ id: PANE })
      return 'The score pane cannot be shown here.'
    }
  } catch {
    return 'The score pane needs a newer Claude Code.'
  }
  isScoreOpen = true
  await fillBoard($)
  return 'The score pane is open.'
}

async function setGoal($: EngineInterface, args: string): Promise<string> {
  await settle($)
  const { next, say } = Goals.command(await readGoal($), args, Goals.folderOf(await $.session.cwd(), house))
  if (!next) return say
  try {
    const ran = await $.process.run(['/bin/sh', '-c', PUBLISH, 'sh', agentsFolder(), 'goal.json', ''], { stdin: JSON.stringify(next) + '\n' })
    if (ran.exitCode !== 0) return 'The goal could not be saved.'
  } catch {
    return 'The goal could not be saved.'
  }
  cache.delete(`${agentsFolder()}/goal.json`)
  await update($, snap, v => ({ ...v, goal: next }))
  return say
}

// At most once a second, and only after something changed.
async function publish($: EngineInterface, now: number) {
  for (const beat of agents.values()) if (beat.isHeard) Object.assign(beat, { moved: now, isHeard: false })
  if (mine.isHeard) Object.assign(mine, { moved: now, isHeard: false, isDirty: true })
  if (!mine.isDirty) return
  mine.isDirty = false
  wroteAt = now
  const sweep = mine.isFirst ? 'sweep' : ''
  mine.isFirst = false
  try {
    const id = await $.session.id()
    await $.process.run(['/bin/sh', '-c', PUBLISH, 'sh', `${agentsFolder()}/live`, id, sweep],
      { stdin: JSON.stringify({ id, at: now, moved: mine.moved, out: mine.out, close: closing }) + '\n' })
  } catch {} // the others then see this session without a live count
}

async function readOthers($: EngineInterface) {
  const folder = `${agentsFolder()}/live`
  const files = await listing($, folder)
  if (!files) return
  prune(folder, files)
  const id = await $.session.id()
  const found: Record<string, Beat | null> = {}
  for (const a of listed_) {
    if (a.id === id || !a.live || a.tool !== 'claude' || /[^\w-]/.test(a.id)) continue
    // A session on an older mod writes none.
    found[a.id] = (await load($, `${folder}/${a.id}`, files.get(a.id), beatOf)) ?? null
  }
  others = found
}

// Claude Code's own file on each session changes at a turn's start and end: the slow tick is often enough.
async function readStates($: EngineInterface, files: Map<string, string> | undefined) {
  // With the list closed only the header's counts need them: a session can go only where a note says so or it is new.
  // Held from here on: the list may open while the files are read.
  const isFull = isListOpen
  const notes: any = isFull ? undefined : (noteFile as any)?.sessions ?? {}
  const folder = `${house}/.claude/sessions`
  const said: typeof states = {}
  const id = await $.session.id()
  for (const a of listed_) {
    if (a.id === id || !a.live || a.tool !== 'claude' || !a.pid) continue
    if (notes && !news.has(a.id) && !/^(done|open)$/.test(notes[a.id]?.state)) continue
    // Without it the list's group says whether its turn has ended.
    const own: any = await load($, `${folder}/${a.pid}.json`, files?.get(`${a.pid}.json`), JSON.parse)
    if (own?.sessionId === a.id) said[a.id] = { status: String(own.status), since: Number(own.statusUpdatedAt) / 1000 || 0 }
  }
  states = said
  hasAllStates = isFull
}

// One `ps` for all of them. A percent needs two readings, so the first says nothing.
async function sample($: EngineInterface, now: number) {
  try {
    // Without command lines, which cost three times as much; those are asked for only where commands run.
    const { exitCode, stdout } = await $.process.run(['/bin/ps', '-axo', 'pid=,ppid=,etime=,time=,ucomm='])
    if (exitCode !== 0) return
    let all = processesOf(stdout, known)
    forget(all, known)
    const before = processes && now - processes.at < 20_000 ? processes : undefined
    const alive = listed_.filter(a => a.live && a.pid)
    const wanted = unread(all, alive.map(a => a.pid!), known)
    if (wanted.some(pid => all.get(pid)!.age >= WORTH_ASKING)) {
      // One that has ended meanwhile makes `ps` answer 1; the rest it still prints.
      const lines = await $.process.run(['/bin/ps', '-ww', '-o', 'pid=,command=', '-p', wanted.join(',')])
      learn(lines.stdout, all, known)
      all = processesOf(stdout, known)
    }
    cpu = before
      ? Object.fromEntries(alive.map(a => [a.id, steady(cpu[a.id], percentOf(before.all, all, a.pid!, now - before.at))]))
      : {}
    commands = Object.fromEntries(alive.flatMap(a => {
      const found = commandOf(all, a.pid!)
      return found ? [[a.id, found]] : []
    }))
    processes = { at: now, all }
  } catch {}
}

// Redraws only when something moves or what is on screen has changed; ages are in whole minutes.
async function paint($: EngineInterface, now: number) {
  const helpers = Object.fromEntries([...agents].map(([id, b]) => [id, { out: b.out, moved: b.moved }]))
  const all: Record<string, Beat> = { ...helpers }
  for (const [id, beat] of Object.entries(others)) if (beat) all[id] = beat
  const moved = Object.keys(all).filter(id => isMoving(all[id], now))
  // With the list closed nothing climbs.
  const was = isListOpen ? { shown: climbed } : undefined
  const shown = Object.fromEntries(moved.map(id => [id, was ? toward(was.shown[id], all[id]!.out) : all[id]!.out]))
  const notes = Object.fromEntries(listed_.map(a => {
    const state = states[a.id]
    return [a.id, news.has(a.id) ? NEW : noteFor(noteFile, a.id, state?.status === 'idle' ? state.since : a.replied, 0, now)]
  }))
  // When tokens last moved is printed in minutes; the millisecond alone is no change.
  const seen = Object.fromEntries(Object.entries(others).map(([id, b]) => [id, b && [b.out, Math.floor(b.moved / 60_000)]]))
  const running = Object.entries(commands).map(([id, c]) => [id, c.kind, c.name, Math.floor(c.age / 60)])
  const known = JSON.stringify([seen, Object.keys(helpers).map(id => [id, helpers[id]!.out]), cpu, moved, shown, states, running, notes, Math.floor(now / 60_000)])
  if (moved.length === 0 && known === painted) return
  painted = known
  climbed = shown
  await update($, moving, v => ({ now, beat: moved.length ? v.beat + 1 : v.beat, others, helpers, cpu, shown, states, commands, notes }))
}

const isLively = () => Object.values(cpu).some(p => p >= RUNNING_CPU)
  || Object.values(others).some(b => isMoving(b, lastBeat)) || [...agents.values()].some(b => isMoving(b, lastBeat))

// The list opened or closed: look at once, and at everything.
const switched = (isNowOpen: boolean) => {
  isListOpen = isNowOpen
  hasAllStates = false
  wake()
}

export const register: Register = on => {
  on('turn.step', async function* ($, e, next) {
    const agent = e.agentId
    if (!agent && e.turnId !== mine.turn) Object.assign(mine, { turn: e.turnId, out: 0, isDirty: true })
    // Only marks: the timer reads the clock and writes, so that no piece of a reply waits.
    const heard = (tokens = 0) => {
      mine.out += tokens
      mine.isHeard = true
      wake()
      if (!agent) return
      const beat = agents.get(agent) ?? { out: 0, moved: 0, isHeard: false }
      agents.set(agent, { out: beat.out + tokens, moved: beat.moved, isHeard: true })
    }
    const stream = next(e)
    for await (const chunk of stream) {
      if (chunk.kind === 'text' || chunk.kind === 'thinking' || chunk.kind === 'tool' || chunk.kind === 'input') heard()
      yield chunk
    }
    const result = await stream.result
    if (result.usage) heard(Number(result.usage.output_tokens) || 0)
    return result
  })

  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const ran = await next(e)
    if (ran.deny === undefined && COMMITS.test(e.command) && COMMITTED.test(ran.text ?? '')) committed.add(e.agentId ?? '')
    return ran
  }).catch(($, e, next) => next(e)) // a command is never held up over its count

  on('session.state', async ($, e, next) => {
    if (e.status === 'idle') {
      ended = await $.clock.now()
      await readNew($)
      try {
        await nameLine($, titleOf(await ownFile($)))
      } catch {} // without a name the line stands as it did
    }
    const isNew = e.status === 'idle' && news.has(await $.session.id())
    await update($, doing, () => e.status)
    // What was known belongs to the reply before; the next tick reads the note again.
    await update($, snap, v => ({ ...v, note: isNew ? NEW : { state: 'checking', words: '' } }))
    return next(e)
  })

  on('classic.UserPromptSubmit', async ($, e, next) => {
    const done = await next(e)
    try {
      const own = await ownFile($)
      const root = (await $.session.repo())?.root
      const title = done.sessionTitle ? undefined : titleFor(root?.replace(/\/+$/, '').split('/').pop(), own)
      await nameLine($, titleOf(own), title ?? done.sessionTitle ?? titleOf(own))
      if (title) return { ...done, sessionTitle: title }
    } catch {} // a prompt is never held up over its session's name
    return done
  }).catch(($, e, next) => next(e))

  on('turn.complete', async ($, e, next) => {
    const u = e.usage
    // The score and the daily summary count every line, so another maker's model adds none.
    if (u && /claude/i.test(u.model)) {
      try {
        const at = await $.clock.now()
        const d = new Date(at)
        const folder = (await $.session.repo())?.root ?? (await $.session.root())
        const line = JSON.stringify({
          t: Math.floor(at / 1000), s: await $.session.id(), p: folder.replace(/\/+$/, '').split('/').pop(), m: u.model,
          i: u.input_tokens, o: u.output_tokens, w: u.cache_creation_input_tokens, h: u.ephemeral_1h_input_tokens ?? 0,
          r: u.cache_read_input_tokens, a: await kindOf($, e.agentId), ok: committed.delete(e.agentId ?? '') ? 1 : undefined,
        })
        await settle($)
        await $.process.run(['/bin/sh', '-c', APPEND, 'sh', agentsFolder(),
          `usage-${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}.jsonl`], { stdin: line + '\n' })
      } catch {} // a turn is never held up or lost over its count
    }
    return next(e)
  })

  on('session.start', async ($, e, next) => {
    stopRoll?.()
    committed.clear()
    installed = { at: -LOOK_MS }
    counted = { day: '', sig: '', tally: null, total: 0, sessions: {} }
    older = null
    cleaned = ''
    isScoreOpen = false
    mine = { turn: '', out: 0, moved: 0, isHeard: false, isDirty: true, isFirst: true }
    agents = new Map()
    others = {}
    cpu = {}
    states = {}
    commands = {}
    noteFile = null
    news = new Set()
    hot?.cancel()
    hot = undefined
    drawn = ''
    cache = new Map()
    house = ''
    linuxData = undefined
    known = new Map()
    kinds = { at: 0, names: {} }
    lastBeat = 0
    closing = undefined
    wroteAt = 0
    processes = undefined
    listed_ = []
    isListOpen = false
    hasAllStates = false
    climbed = {}
    fast?.cancel()
    fast = undefined
    painted = ''
    // The day's score from its file, then the number on the line: it rolls up and never passes it.
    const countDay = async () => {
      const d = new Date(await $.clock.now())
      const day = `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`
      const path = `${agentsFolder()}/usage-${day}.jsonl`
      const marked = await mark($, path)
      if (marked === undefined) return // the score stays as it was
      const sig = marked || 'none' // no turn yet today
      if (day === counted.day && sig === counted.sig) return
      let found: Tally | null = null
      if (sig !== 'none') {
        try {
          found = tally(await $.fs.read(path))
        } catch {
          return // the next tick tries again
        }
      }
      const before = counted
      counted = { day, sig, tally: found, ...(found ? scoreFrom(found) : { total: 0, sessions: {} }) }
      const to = counted.total
      const isNewDay = before.day !== day
      // What this load finds first is no rise; a new day starts at 0.
      if (before.day === '') return void (await update($, score, () => ({ shown: to, gain: 0 })))
      if (!isNewDay && to === before.total) return
      // Before anything is awaited, or a roll still going would write over a new day's 0.
      stopRoll?.()
      if (isNewDay) await update($, score, () => ({ shown: 0, gain: 0 }))
      const now = await read($, score)
      if (to <= now.shown) return void (await update($, score, () => ({ shown: to, gain: 0 })))
      const from = now.shown
      const gain = now.gain + to - (isNewDay ? 0 : before.total)
      // Several turns in one rise are summed.
      const wrote = (now.gain > 0 ? now.wrote ?? 0 : 0) + (found?.written ?? 0) - (isNewDay ? 0 : before.tally?.written ?? 0)
      let step = 0
      const timer = $.clock.every(STEP_MS, async () => {
        step += 1
        const shown = step >= ROLL_STEPS ? to : from + Math.floor(((to - from) * step) / ROLL_STEPS)
        if (step >= GAIN_STEPS) timer.cancel()
        if (step <= ROLL_STEPS || step >= GAIN_STEPS) {
          await update($, score, () => ({ shown, gain: step >= GAIN_STEPS ? 0 : gain, wrote }))
        }
      })
      stopRoll = () => timer.cancel()
    }

    recount = countDay

    const tick = async () => {
      await settle($)
      const folder = agentsFolder()
      await countDay()
      await clean($, dayName(new Date(await $.clock.now())))
      const id = await $.session.id()
      const read_ = async (name: string): Promise<any> => load($, `${folder}/${name}`, await mark($, `${folder}/${name}`), JSON.parse)
      const file = await read_('agents.cache')
      const notes = await read_('notes.json')
      const agentsNow: AgentInfo[] = await $.agent.list()
      // The names of one's own kinds, asked for only when there is a helper to name, once a minute.
      const at = await $.clock.now()
      if (agentsNow.length && at - kinds.at > 60_000) {
        kinds = { at, names: {} }
        try {
          kinds.names = JSON.parse(await $.fs.read(`${house}/.config/mtats/agent.json`)).kinds ?? {}
        } catch {}
      }
      const helpers: Helper[] = agentsNow
        // One that ended its turn still reads as waiting for as long as something of its own holds it.
        .filter((a: AgentInfo) => ['pending', 'running', 'waiting'].includes(a.status)
          && !['failed', 'killed', 'paused'].includes(a.taskStatus)
          && (a.taskStatus !== 'completed' || a.status === 'waiting'))
        .map((a: AgentInfo) => ({
          id: a.id,
          name: (a.description || a.name || a.type).replace(/\s+/g, ' '),
          kind: kindName(a.type, kinds.names),
          model: modelName(a.model),
          startTime: a.startTime,
          tokens: 0, // printed nowhere
          held: a.taskStatus === 'completed',
        }))
        .sort((a, b) => Number(a.held) - Number(b.held))
      const now = await $.clock.now()
      // Its context size is printed nowhere and changes all the time: kept, it would redraw the lines for nothing.
      const sessions: Session[] | null = Array.isArray(file?.agents) ? file.agents.map(({ tokens, ...a }: Session) => a) : null
      // To the second, where the helper has it for this session; the status line says it to the hour.
      const own = await read_(`claude-${id}.json`)
      const resetsAt: number | undefined = typeof own?.reading?.resetsAt === 'number' ? own.reading.resetsAt : undefined
      const files = await readNew($)
      const cwd = await $.session.cwd()
      if (now - installed.at >= LOOK_MS) installed = { at: now, newer: await newerThanRunning($, cwd) }
      const value: Snap = {
        newer: installed.newer,
        now,
        id,
        cwd: homely(cwd),
        top: firstLine(status),
        helpers,
        tasks: Math.max(0, tasks - helpers.filter(a => !a.held).length),
        sessions,
        points: counted.sessions,
        resetsAt,
        note: news.has(id) ? NEW : noteFor(notes, id, sessions?.find(a => a.id === id)?.replied, ended, now),
        goal: await readGoal($),
        ended: endedToday(counted.tally, sessions),
      }
      // The words alone: the why can quote a note.
      const verdict = ownVerdict(await read($, doing), sessions?.find(a => a.id === id), helpers, value.note).text
      const isNewVerdict = verdict !== closing?.verdict
      if (isNewVerdict) closing = { verdict, at: now }
      if (isNewVerdict || now - wroteAt >= FRESH_MS) {
        mine.isDirty = true
        wake()
      }
      // Only what is printed counts as news, and ages are printed in minutes.
      const printed = JSON.stringify({ ...value, now: Math.floor(now / 60_000) })
      if (printed !== drawn) await update($, snap, () => value)
      drawn = printed
      noteFile = notes
      listed_ = sessions ?? []
      await readStates($, files)
      const isHot = value.top.split(' | ').some(p => weekOf(p, leftOf(resetsAt, now))?.pace === 'far')
      if (isHot) hot ??= $.clock.every(GLOW_MS, () => update($, glowing, v => !v))
      else {
        hot?.cancel()
        hot = undefined
      }
      // A list left open by the load before has no clock yet.
      if (isListOpen) wake()
      // With the list closed there is no fast clock. The counts still need to know who uses the processor, so
      // `ps` is asked from here, no more often than with the list open.
      else {
        lastBeat = now
        await readOthers($)
        const isAny = listed_.some(a => a.live && a.pid && a.id !== id)
        if (isAny && (!processes || now - processes.at >= (isLively() ? 5000 : 15_000))) await sample($, now)
      }
      await paint($, now)
      if (isScoreOpen) {
        if (older?.today !== counted.day) await readOlder($, counted.day)
        await showBoard($)
      }
    }
    let beats = 0
    let isBusy = false
    const hasNews = () => mine.isHeard || mine.isDirty || [...agents.values()].some(b => b.isHeard)
    const isGlowing = () => [...Object.values(others), ...agents.values()].some(b => isMoving(b, lastBeat))
    const beat = async () => {
      beats += 1
      if (isBusy) return
      if (!isListOpen && !hasNews()) {
        fast?.cancel()
        fast = undefined
        return
      }
      const isWriting = beats % 2 === 0 && hasNews()
      if (!isWriting && (!isListOpen || (beats % 2 === 1 && !isGlowing()))) return
      isBusy = true
      try {
        const now = await $.clock.now()
        if (isWriting) await publish($, now)
        if (!isListOpen) return
        lastBeat = now
        // Something moving is looked at often; with everything still, far less.
        const lively = isLively()
        const isReading = !hasAllStates || beats % (lively ? 2 : 8) === 0
        const isSampling = !processes || now - processes.at >= (lively ? 2500 : 15_000)
        if (isReading) await readOthers($)
        if (!hasAllStates) await readStates($, await readNew($))
        if (isSampling) await sample($, now)
        if (isReading || isSampling || isGlowing()) await paint($, now)
      } finally {
        isBusy = false
      }
    }
    wake = () => { fast ??= $.clock.every(LIVE_MS, beat) }
    await tick()
    // A pane left open by the load before.
    if (await isUp($)) {
      isScoreOpen = true
      await fillBoard($)
    }
    $.clock.every(5000, tick)
    wake()
    try {
      await $.command.register({ name: 'mtats', description: 'Show or hide your other sessions under the prompt', argumentHint: '[score | goal <sentence>]', immediate: true })
    } catch {} // the name is taken: Show and Hide still take a click
    return next(e)
  })

  // The keyboard's way to what a click on Show or Hide does.
  on('command.run', { command: 'mtats' }, async ($, e) => {
    if (e.args?.trim() === 'score') return { text: await toggleScore($) }
    const asked = /^\s*goal(\s|$)/.exec(e.args ?? '')
    if (asked) return { text: await setGoal($, e.args!.slice(asked[0].length)) }
    await update($, from, () => 0)
    await update($, isOpen, v => !v)
    switched(await read($, isOpen))
    return { text: (await read($, isOpen)) ? 'Other sessions are shown.' : 'Other sessions are hidden.' }
  })

  on('ui.close', async ($, e, next) => {
    const done = await next(e)
    if (e.id === PANE) await closed($)
    return done
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const ui = $.ui.resolve(e)
    const state = await read($, board)
    if (!state) return <ui.Text dimColor>Reading…</ui.Text>
    const { view, copied } = state
    return drawBoard(ui, view, copied, e.props.bodyColumns, async press => {
      const card = cardOf(view)
      let isCopied = false
      try {
        isCopied = (await $.ui.copy({ text: card, surface: press.surface })).isCopied
      } catch {}
      await update($, board, was => was && { ...was, copied: { isCopied, card } })
    })
  })

  on('ui.render', { component: 'StatusLine' }, async ($, e, next) => {
    status = e.props.text ?? ''
    const s = await read($, snap)
    const { value: mode = 'default' } = await $.state.get({ plugin: 'engine', key: 'mode' } as const)
    const { Box, Text } = $.ui.resolve(e)
    const line = status ? firstLine(status) : s.top
    const { shown, gain, wrote } = await read($, score)
    // The goal stands first and keeps its room, up to a third of the line.
    const goal = s.goal?.goal && e.props.columns >= 60 ? cut(s.goal.goal, Math.min(40, Math.floor(e.props.columns / 3))) : ''
    const top = topLine(line, mode, e.props.columns - 1 - (goal ? cols(goal) + 3 : 0), s.tasks, shown, gain, leftOf(s.resetsAt, s.now), await read($, glowing), wrote, await read($, label))
    const general = (
      <Text wrap="truncate">
        {goal && <Text bold>{goal}</Text>}{goal && <Text dimColor> · </Text>}
        {top.map((p, i) => <Text key={String(i)} color={p.color} bold={p.bold} dimColor={p.dim}>{p.text}</Text>)}
      </Text>
    )
    // Somebody else's status line stays, with the mode under it.
    if (e.props.isManaged || (line && !isOurs(line))) return <Box flexDirection="column">{await next(e)}{general}</Box>
    return general
  })

  // Every row of Claude Code's own, whatever its state: our list says what runs. With all of them hidden its
  // `main` row, which no mod is asked about, is not drawn either. Elsewhere there is no list of ours.
  on('ui.render', { component: 'AgentRow' }, ($, e, next) =>
    next(e.surface === 'terminal' ? { ...e, props: { ...e.props, isHidden: true } } : e))

  on('ui.render', { component: 'PromptHint' }, async ($, e, next) => {
    tasks = [...e.props.hint.matchAll(/(\d+) (?:background tasks?|shells?|monitors?)\b/g)].reduce((n, m) => n + Number(m[1]), 0)
    if (e.surface !== 'terminal') return next(e)
    const s = await read($, snap)
    const open = await read($, isOpen)
    isListOpen = open
    const l = await read($, moving)
    const quietOpen = await read($, isQuietOpen)
    const { Box, Button, Text } = $.ui.resolve(e)
    const width = Math.max(20, (e.viewport?.columns ?? 80) - 4)
    const { value: mode = 'default' } = await $.state.get({ plugin: 'engine', key: 'mode' } as const)
    const covered = (LABELS[mode] ?? '').length
    // A narrow terminal, a phone over SSH among them: shorter words, and the columns one can do without go.
    const isNarrow = width < 60

    const others = (s.sessions ?? []).filter(a => a.id !== s.id)
    const live = others.filter(a => groupOf(a) < 3)
    const percent = (a: Session) => l.cpu[a.id] ?? 0
    // The one definition of moving, for counts, rows and words: tokens arrived (its helpers' included), or its
    // processes used the processor in the last look.
    const moves = (a: Session) => groupOf(a) !== 0 && (isMoving(l.others[a.id], l.now) || percent(a) >= RUNNING_CPU)
    // Claude Code's own word on the session, or else what the list's group means.
    const statusOf = (a: Session) => l.states[a.id]?.status ?? (groupOf(a) >= 2 ? 'idle' : 'busy')
    const verdictOf = (a: Session): Verdict | null => {
      if (a.tool !== 'claude') return null
      const status = statusOf(a)
      const command = l.commands[a.id]
      if (groupOf(a) === 0 || status === 'waiting') return canClose('waiting', 0, 0, null)
      if (moves(a)) return { text: 'Keep open', why: 'working', color: 'error' }
      if (status === 'busy') return canClose('busy', 0, 0, null)
      // Never safe on a guess.
      if (command?.kind === 'stuck') return { text: 'Look before closing', why: `background command: ${command.name}`, color: 'warning' }
      if (command) return { text: 'Keep open', why: `waiting: ${command.name}`, color: 'error' }
      if (status === 'shell') return { text: 'Look before closing', why: 'a background command is running', color: 'warning' }
      // Without Claude Code's own word, that it is at its prompt is only a guess.
      if (status !== 'idle' || !l.states[a.id]) return { text: 'Look before closing', why: '', color: 'warning' }
      return canClose('idle', 0, a.subtasks ?? 0, l.notes[a.id] ?? null)
    }
    const isClosable = (a: Session) => /^(Safe to close|Can be closed)$/.test(verdictOf(a)?.text ?? '')
    const active = live.filter(a => groupOf(a) < 2 || moves(a))
    // The ones that can go are never folded away.
    const closable = live.filter(a => !active.includes(a) && isClosable(a))
    const quiet = live.length - active.length - closable.length
    const stopped = others.length - live.length
    const waiting = active.filter(a => groupOf(a) === 0)
    const since = (a: Session) => (a.started ? age(s.now - a.started * 1000) : '-')
    // Claude Code gives the lines under the prompt less than half the window and cuts the rest without a word.
    const newer = isNewer(s.newer, VERSION) ? s.newer : undefined
    const spare = Math.floor((e.viewport?.rows ?? 40) / 2) - 8 - (newer ? 1 : 0) - Math.min(s.helpers.length, MAX_HELPERS + 1)
    // The goal, what to do next and the threads, over the opened list; they leave it half of the room.
    const members = membersOf(s.sessions)
    const todo = s.goal?.goal ? Goals.nextText(s.goal, members) : ''
    const goalRows = !open || !s.goal?.goal ? [] : [`  Goal: ${s.goal.goal}`, ...(todo ? [`  Next: ${todo}`] : []),
      ...Goals.threadsOf(s.goal, members, s.ended).map(t => `    ${cut(t.folder, 20)}  ${Goals.threadText(t)}`)].slice(0, spare < 4 ? 0 : Math.floor(spare / 2))
    const room = Math.max(1, spare - goalRows.length)
    const open_ = [...active, ...closable]
    const fold = quiet > 0 ? 1 : 0
    const rest_ = quietOpen ? live.filter(a => !open_.includes(a)) : []
    const isWhole = open_.length + rest_.length + fold + (stopped ? 1 : 0) <= room
    // Where not all fit, the ones that can go stand right under those that need you, not off the first page.
    const first2 = (a: Session) => (groupOf(a) === 0 ? 0 : isClosable(a) ? 1 : 2)
    if (!isWhole) open_.sort((a, b) => first2(a) - first2(b))
    const all = [...open_, ...rest_]
    // With no row to spare for the quiet ones, their button stands beside the other.
    const isTight = !isWhole && fold === 1 && room < 3
    const size = isWhole ? all.length : Math.max(1, room - 1 - (isTight ? 0 : fold))
    // The last rows fill the list too, so that the button stays where it is.
    const first_ = Math.min(await read($, from), Math.max(0, all.length - size))
    const listed = all.slice(first_, first_ + size)
    const isLast = first_ + size >= all.length
    const drawnAt = Math.max(l.now, s.now)
    const shown = s.helpers.slice(0, MAX_HELPERS)
    const liveText = (id: string, isOn: boolean) => {
      if (!isOn) return ''
      const n = l.shown[id] ?? 0
      return n > 0 && !isNarrow ? `\u25cf ${tokensText(n)} tok` : '\u25cf'
    }
    const helperMoves = (a: Helper) => !a.held && isMoving(l.helpers[a.id], l.now)
    const helperWord = (a: Helper) => {
      if (a.held) return 'finished, job still runs'
      const moved = l.helpers[a.id]?.moved
      return helperMoves(a) ? 'working' : moved ? `no tokens ${ago(drawnAt - moved)}` : 'no tokens'
    }
    const stateOf = (a: Session) => {
      if (moves(a)) return 'working'
      if (groupOf(a) === 0 || groupOf(a) === 3) return saysOf(a, s.now)
      const command = l.commands[a.id]
      const isEnded = /^(idle|shell)$/.test(statusOf(a))
      if (command?.kind === 'waiting') return `waiting: ${command.name}`
      if (command && isEnded) return `${isNarrow ? 'stuck?' : 'command probably stuck'} ${ago(command.age * 1000)}`
      // The list's own word may be "running", which would say it moves: only the time of a reply is taken from it.
      if (isEnded) return news.has(a.id) ? 'new' : a.replied ? saysOf(a, s.now) : a.tool === 'claude' ? 'at its prompt' : 'not moving'
      const beat = l.others[a.id]
      if (!beat) return 'in a turn'
      return beat.moved ? `no tokens ${ago(drawnAt - beat.moved)}` : 'no tokens'
    }
    const liveCells = [...shown.map(a => liveText(a.id, helperMoves(a))), ...listed.map(a => liveText(a.id, moves(a)))]
    const liveWidth = Math.max(0, ...liveCells.map(x => x.length))
    // Both lists share the first columns, wide enough together to clear what Claude Code draws at the left.
    const stateWidth = Math.min(isNarrow ? 16 : 26, Math.max(9, ...listed.map(a => cols(stateOf(a))), ...shown.map(a => cols(helperWord(a)))))
    const verdicts = listed.map(verdictOf)
    // Below this the long verdicts would squeeze the names.
    const said = (v: Verdict | null) => (width < 116 && v?.text === 'Checking if it can be closed' ? 'Checking' : v?.text ?? '')
    const verdictWidth = isNarrow ? 0 : Math.max(0, ...verdicts.map(v => said(v).length))
    const lead = (state: string[], tokens: string[], verdict: string[], time: string[], model: string[]): Column[] => [
      { cells: state.map(x => pad(cut(x, stateWidth), stateWidth)) },
      ...(liveWidth ? [{ cells: tokens.map(x => x.padEnd(liveWidth)) }] : []),
      ...(verdictWidth ? [{ cells: verdict.map(x => x.padEnd(verdictWidth)) }] : []),
      { cells: time.map(x => x.padStart(3)) }, { cells: model.map(x => (width < 80 ? '' : pad(cut(x, 10), 10))) }]
    const at = liveWidth ? 1 : 0
    const atVerdict = verdictWidth ? 1 : 0
    const helperRows = table([
      ...lead(shown.map(helperWord), liveCells.slice(0, shown.length), shown.map(() => ''), shown.map(a => age(s.now - a.startTime)), shown.map(a => a.model)),
      { name: true, cells: shown.map(a => a.name) },
      { drop: 3, cells: shown.map(a => a.kind) },
    ], width - 4)
    const unlisted = [all.length > listed.length && `${first_ + 1}–${first_ + listed.length} of ${all.length}`, stopped > 0 && `${stopped} stopped`]
      .filter(Boolean).join(', ')
    const otherRows = table([
      ...lead(listed.map(stateOf), liveCells.slice(shown.length), verdicts.map(said), listed.map(since),
        listed.map(a => a.model ?? TOOLS[a.tool] ?? '-')),
      { name: true, cells: listed.map(a => a.name) },
      // Why, where the state does not already say it.
      { drop: 2, cells: listed.map((a, i) => {
        const why = verdicts[i]?.why ?? ''
        return groupOf(a) === 0 || stateOf(a).includes(why) || why === 'working' || why.startsWith('in a turn') ? '' : cut(why, 40)
      }) },
      // The processor goes before the live number does, which never goes; the day's points go first.
      { drop: 2, cells: listed.map(a => (percent(a) >= 1 ? `${percent(a)}% cpu` : '')) },
      { drop: 3, cells: listed.map(a => (statusOf(a) === 'busy' && a.tool === 'claude' && l.others[a.id] === null ? 'reload for live tokens' : '')) },
      { drop: 3, cells: listed.map(a => pointsText(s.points?.[a.id])) },
    ], width - 4)
    const glow = { color: GLOW[l.beat % GLOW.length], bold: true }

    const own = s.sessions?.find(a => a.id === s.id)
    const close = ownVerdict(await read($, doing), own, s.helpers, s.note)
    const sign = `● ${close.text}`
    // First, as it says what this terminal is for; cut in the middle, so that a worktree keeps its name.
    const place = (isNarrow ? '' : 'This session · ') + (s.cwd ? cut(s.cwd, Math.max(12, Math.min(40, width - 60))) + ' · ' : '')
    const rest = (close.why && `: ${close.why}`) + (own?.name ? ` · ${cut(own.name, Math.max(40, width - place.length - sign.length - close.why.length - 15))}` : '')
    const first = waiting[0]
    const summary = isNarrow ? 'Others' : 'Other sessions'
    const working = active.filter(moves).length
    // Without word of its tokens, a turn is not one that has stopped.
    const inTurn = active.filter(a => stateOf(a) === 'in a turn').length
    const still = active.length - waiting.length - working - inTurn
    const safe = live.filter(a => verdictOf(a)?.text === 'Safe to close').length
    const all_ = [[working, 'working'], [inTurn, 'in a turn'], [still, 'not moving'], [quiet, 'quiet'], [safe, 'safe to close']] as const
    const joined = (gone: string[]) => all_.filter(([n, w]) => n > 0 && !gone.includes(w)).map(([n, w]) => `${n} ${w}`).join(' · ')
    let counts = joined([]) || (first ? '' : '0 working')
    // The button that goes to the first of them, in the list's order.
    const dot = first ? `● ${waiting.length} need${waiting.length === 1 ? 's' : ''} you` : ''
    let need = ''
    let head = summary
    if (first && !open) {
      // A name stands whole while there are words that matter less: they go one at a time, least first.
      const LEAST = ['quiet', 'not moving', 'in a turn', 'working', 'safe to close']
      // The button and the gap stand before the words.
      const length = (name: string) => cols([head, [name, counts].filter(Boolean).join(' · ')].join(' · ')) + cols(dot) + 12
      let when = `, ${since(first)}`
      for (let gone = 0; length(first.name + when) > width && gone <= LEAST.length + 1; gone++) {
        if (gone < LEAST.length) counts = joined(LEAST.slice(0, gone + 1))
        else if (gone === LEAST.length) head = 'Others'
        else when = ''
      }
      need = `${cut(first.name, Math.max(8, cols(first.name) - Math.max(0, length(first.name + when) - width)))}${when}`
    }
    const tail = [need, counts].filter(Boolean).join(' · ')
    // The app brings the terminal tab of that session to the front.
    const jump = async (a: Session) => {
      const { exitCode } = await $.process.run([linuxData ? '/usr/bin/xdg-open' : '/usr/bin/open', a.link ?? 'mtats://agent/' + a.id])
      if (exitCode !== 0) await $.ui.toast('mtats is not running, so it cannot open that session.')
    }
    // Claude Code's own /rename names the session and writes the title of its tab, in every terminal that takes one.
    const rename = async () => {
      if ((await $.prompt.read()).text.trim()) return $.ui.toast('Send or clear what you typed, then rename.')
      await $.prompt.fill({ text: `/rename ${own?.name ?? ''}` })
    }
    const wordStyle = (a: Session): Omit<Part, 'text'> =>
      groupOf(a) === 0 ? { color: 'warning', bold: true } : moves(a) ? glow
        : /^(stuck\?|command probably stuck) /.test(stateOf(a)) ? { color: 'warning' } : stateOf(a).startsWith('waiting:') ? {} : { dim: true }

    const otherRow = (a: Session, i: number) => {
      const cells = otherRows[i]!
      const [word, tokens, verdict] = [cells[0]!, at ? cells[1]! : '', atVerdict ? cells[1 + at]! : '']
      const [time, model, name, ...rest] = cells.slice(1 + at + atVerdict)
      const style = wordStyle(a)
      // Keeping a session open is the usual case and does not shout.
      const close = verdictOf(a)
      const closeColor = close?.color === 'error' ? undefined : close?.color
      const row = (
        <Text wrap="truncate">
          <Text color={style.color} bold={style.bold} dimColor={style.dim}>{word}</Text>
          <Text color={glow.color} bold>{tokens}</Text><Text color={closeColor} dimColor={!closeColor}>{verdict}</Text><Text dimColor>{time}{model}</Text>
          {moves(a) ? name : <Text dimColor={groupOf(a) !== 0}>{name}</Text>}<Text dimColor>{rest.join('')}</Text>
        </Text>
      )
      return (
        <Box paddingLeft={2} key={a.id}>
          <Button key={'open-' + a.id} plain label={a.name} onPress={() => jump(a)}>{row}</Button>
        </Box>
      )
    }
    const quietButton = (
      <Button key="quiet" label={quietOpen ? 'Hide quiet' : 'Show quiet'} onPress={async () => {
        // Straight to the quiet ones, which come last.
        await update($, from, () => (quietOpen ? 0 : open_.length))
        await update($, isQuietOpen, v => !v)
      }} />
    )
    const busy = listed.filter(a => open_.includes(a)).length

    return (
      // With a width of its own: lines that ask for more make Claude Code squeeze its label, and ours slide off the edge.
      <Box flexDirection="column" marginLeft={-covered} width={width} flexShrink={0}>
        {/* The band starts left of the place the engine gave it, and clicks are taken only over that place unless
            the tree holds an absolute Box. This empty one makes every column react. */}
        <Box position="absolute" top={0} left={0} width={1} height={1} />
        <Box gap={1}>
          <Text wrap="truncate">{place}<Text color={close.color} bold={!!close.color} dimColor={!close.color}>{sign}</Text>{rest.padEnd(Math.max(0, covered - place.length - sign.length))}</Text>
          <Button key="rename" plain label="Rename this session and its tab" onPress={rename}><Text dimColor>✎</Text></Button>
          {!isNarrow && (
            <Button key="score" plain label="How your score works" onPress={async () => {
              const said = await toggleScore($)
              if (!/is (open|closed)\.$/.test(said)) await $.ui.toast(said)
            }}><Text dimColor>score?</Text></Button>
          )}
        </Box>
        {newer && <Text dimColor wrap="truncate">{`mtats ${newer} is here: /reload-plugins`}</Text>}
        {shown.map((helper, i) => (
          <Box paddingLeft={2} key={helper.id}>
            <Button key={'helper-' + helper.id} plain label={helper.name} onPress={async () => { await $.ui.view({ agentId: helper.id }) }}>
              <Text wrap="truncate">
                <Text color={helperMoves(helper) ? glow.color : undefined} bold={helperMoves(helper)} dimColor={!helperMoves(helper)}>{helperRows[i]![0]}</Text>
                <Text color={glow.color} bold>{at ? helperRows[i]![1] : ''}</Text>
                <Text dimColor>{helperRows[i]!.slice(1 + at, 3 + at + atVerdict).join('')}</Text>
                {helperRows[i]![3 + at + atVerdict]}<Text dimColor>{helperRows[i]!.slice(4 + at + atVerdict).join('')}</Text>
              </Text>
            </Button>
          </Box>
        ))}
        {s.helpers.length > MAX_HELPERS && <Text dimColor>{`  and ${s.helpers.length - MAX_HELPERS} more`}</Text>}
        {/* The button comes first, and both its words are as wide: nothing on the line can move it from under a click. */}
        {others.length > 0 && (
          <Box key="others-line" gap={2}>
            <Box key="others-button" flexShrink={0}>
              <Button key="others" label={open ? 'Hide' : 'Show'} onPress={async () => { await update($, from, () => 0); await update($, isOpen, v => !v); switched(!open) }} />
            </Box>
            {first && (
              <Box key="needy-button" flexShrink={0}>
                <Button key="needy" plain label={dot} onPress={() => jump(first)}><Text color="warning" bold>{dot}</Text></Button>
              </Box>
            )}
            <Text wrap="truncate">{head}{tail ? ' · ' : ''}<Text color="warning" bold>{need}</Text>{need && counts ? ' · ' : ''}{counts}</Text>
          </Box>
        )}
        {goalRows.map((row, i) => <Text key={'goal-' + i} dimColor={row.startsWith('    ')} bold={i === 0} wrap="truncate">{row}</Text>)}
        {open && listed.slice(0, busy).map(otherRow)}
        {open && quiet > 0 && !isTight && (
          <Box gap={2}>
            <Text dimColor>{`  ${quiet} quiet`.padEnd(covered)}</Text>
            {quietButton}
          </Box>
        )}
        {open && listed.slice(busy).map((a, i) => otherRow(a, busy + i))}
        {open && unlisted !== '' && (isWhole ? <Text dimColor wrap="truncate">{'  and ' + unlisted}</Text> : (
          <Box gap={2}>
            <Text dimColor wrap="truncate">{`  ${unlisted}`.padEnd(covered)}</Text>
            <Button key="more" label={isLast ? 'Back to top' : 'More'} onPress={() => update($, from, () => (isLast ? 0 : first_ + size))} />
            {isTight && quietButton}
          </Box>
        ))}
      </Box>
    )
  })
}
