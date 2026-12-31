// SPDX-License-Identifier: MIT
// The mtats lines under the prompt: the general line in the status line's place, the sessions in the hint
// line's. It reads Claude Code's own list of helpers and the list the mtats
// helper writes. It makes no request, and its one process is `open`, on a click, with the link of a session.
import { atom, read, update } from 'claude-code'
import type { AgentInfo, Register } from 'claude-code'

import type { Helper, Note, Session, Snap } from '../types'
import { grouped, scoreOf, type Score } from './score'

const EMPTY: Snap = { now: 0, id: '', top: '', helpers: [], tasks: 0, sessions: null, note: null }
const snap = atom({ plugin: 'mtats', key: 'snap' } as const, EMPTY)
const isOpen = atom({ plugin: 'mtats', key: 'isOpen' } as const, false)
const doing = atom({ plugin: 'mtats', key: 'doing' } as const, '' as '' | 'busy' | 'waiting' | 'idle')
const isQuietOpen = atom({ plugin: 'mtats', key: 'isQuietOpen' } as const, false)
// The score as the general line prints it: on its way up to the day's, and by how much it just rose.
const score = atom({ plugin: 'mtats', key: 'score' } as const, { shown: 0, gain: 0 })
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
// When this session last stopped, as far as this load of the mod has seen.
let ended = 0
// The day file as last read, so that it is read again only when it changes.
let counted: { day: string; sig: string } & Score = { day: '', sig: '', total: 0, sessions: {} }
let stopRoll: (() => void) | undefined

// One meaning a colour, as in the app: red is bypass or a limit almost gone, orange a limit on its way, yellow
// somebody waiting for you, green at work. Only yellow and a red limit are bold. The theme has no orange.
const ORANGE = '#d9730d'
type Part = { text: string; color?: string; bold?: boolean; dim?: boolean }
const level = (percent: number): Omit<Part, 'text'> =>
  percent >= 90 ? { color: 'error', bold: true } : percent >= 75 ? { color: ORANGE } : {}

// The week is judged by its pace, as in the app: yellow when it would run out before it resets. Its first day
// counts as a whole one. Without a reset time nothing is said. The colour and "on track" come from the same time
// left, so they cannot disagree.
const WEEK_MINUTES = 7 * 1440
const weekOf = (part: string, exact?: number) => {
  const [, percent, rest = '', d = 0, h = 0, m = 0] =
    /^week (\d+)%( resets (?:(\d+)d)?(?:(\d+)h)?(?:(\d+)m)?)?$/.exec(part) ?? []
  if (!percent) return
  const left = exact ?? Number(d) * 1440 + Number(h) * 60 + Number(m)
  const gone = Math.max(WEEK_MINUTES - left, 0)
  return {
    parts: [`week ${percent}%`, ...(left > 0 ? [`on track ${Math.round((gone * 100) / WEEK_MINUTES)}%`] : []), ...(rest ? [rest.trim()] : [])],
    runsOut: left > 0 && (Number(percent) * WEEK_MINUTES) / Math.max(gone, 1440) >= 100,
  }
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

const cut = (s: string, n: number) => {
  if (s.length <= n) return s
  const head = Math.ceil((n - 1) / 2)
  return s.slice(0, head) + '…' + s.slice(s.length - (n - 1 - head))
}

// Whole columns go, the one with the highest `drop` first; only then is a name cut.
type Column = { drop?: number; name?: true; cells: string[] }
const table = (columns: Column[], width: number) => {
  let kept = columns.filter(c => c.name || c.drop === undefined || c.cells.some(Boolean))
  const wide = (c: Column) => Math.max(...c.cells.map(x => x.length))
  const total = () => kept.reduce((n, c) => n + wide(c) + 2, -2)
  for (const drop of [3, 2, 1]) if (total() > width) kept = kept.filter(c => c.drop !== drop)
  const sizes = kept.map(wide)
  const at = kept.findIndex(c => c.name)
  if (at >= 0) sizes[at] = Math.max(8, Math.min(sizes[at]!, width - (total() - sizes[at]!)))
  return (kept[0]?.cells ?? []).map((_, row) =>
    kept.map((c, i) => cut(c.cells[row]!, sizes[i]!).padEnd(sizes[i]!) + '  '))
}

// Reset times go first, then "on track", 5h, effort and the score; never mode, context or week.
export const topLine = (line: string, mode: string, width: number, tasks = 0, score?: number, gain = 0, weekLeft?: number): Part[] => {
  let parts = isOurs(line) ? line.split(' | ').map(p => p.replace('Claude week', 'week')) : []
  parts = parts.filter(p => !/^(All sessions|This session)/.test(p))
  const label = MODES[mode] ?? mode
  const at = parts[0] && !/^(context|5h|week) /.test(parts[0]) ? 1 : 0
  parts.splice(at, 0, label, ...(tasks > 0 ? [`${tasks} background task${tasks === 1 ? '' : 's'}`] : []))
  let tight = false
  parts = parts.flatMap(p => {
    const week = weekOf(p, weekLeft)
    tight ||= !!week?.runsOut
    return week?.parts ?? [p]
  })
  const fits = () => parts.join(' · ').length <= width
  const shorten = () => {
    if (!fits()) parts = parts.filter(p => !p.startsWith('resets ')).map(p => p.replace(/ (resets )?\d+[dhm]\w*$/, ''))
    if (!fits()) parts = parts.filter(p => !p.startsWith('on track '))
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
  const showRise = rise !== '' && parts.join(' · ').length + rise.length <= width
  return parts.flatMap((p, i): Part[] => {
    const lead: Part[] = i ? [{ text: ' · ', dim: true }] : []
    if (i === at) return [...lead, { text: p, color: mode === 'bypassPermissions' ? 'error' : undefined }]
    if (p === mark) return [...lead, { text: p, bold: true }, ...(showRise ? [{ text: rise, color: 'success' }] : [])]
    if (/^(on track|resets) /.test(p)) return [...lead, { text: p, dim: true }]
    const [, used, percent, rest = ''] = /^(.*?(\d+)%)(.*)$/.exec(p) ?? []
    if (!used) return [...lead, { text: p }]
    return [...lead, { text: used, ...(!p.startsWith('week ') ? level(Number(percent)) : tight ? { color: 'warning' } : {}) }, { text: rest, dim: true }]
  })
}

// What each turn cost, for the app's daily summary: one line of JSON for each turn, helpers included, appended
// to the day's file. Only counts, the model and the project's folder name; nothing of what was said.
// One `>>` of one short line: sessions that write at the same moment do not overwrite each other.
const APPEND = 'umask 077; mkdir -p "$1" && cat >> "$1/$2"'

const two = (n: number) => String(n).padStart(2, '0')

// The helper decides the group, the order and the words of each session; here they are only printed.
const groupOf = (a: Session) => a.group ?? (a.live ? Math.min(a.state, 2) : 3)
const saysOf = (a: Session, now: number) => {
  const says = a.says ?? (a.live ? WORDS[a.state] ?? '-' : 'stopped')
  return a.replied ? `${says} ${age(now - a.replied * 1000)} ago` : says
}

// May this tab be closed? Red: something in it would stop. Yellow: nothing would stop, but something is still open and
// easy to lose sight of. Green: neither, and only a note written after the last reply can say so. Any doubt is not green.
export type Verdict = { text: string; why: string; color?: string }
export const canClose = (doing: string, helpers: number, tasks: number, note: Note | null): Verdict => {
  const keep = (why: string) => ({ text: 'Keep open', why, color: 'error' })
  if (doing === 'waiting') return keep('waiting for your answer')
  if (helpers > 0) return keep(`${helpers} helper${helpers === 1 ? '' : 's'} at work`)
  if (doing === 'busy') return keep('working')
  if (tasks > 0) return keep(`${tasks} background task${tasks === 1 ? '' : 's'} running`)
  if (note?.state === 'watching') return keep('timer, ' + note.words)
  if (note?.state === 'waiting') return keep('waiting for ' + note.words)
  if (note?.state === 'open') return { text: 'Can be closed', why: 'still open: ' + note.words, color: 'warning' }
  if (note?.state === 'done') return { text: 'Safe to close', why: '', color: 'success' }
  if (note?.state === 'checking') return { text: 'Checking if it can be closed', why: '' }
  return { text: 'Look before closing', why: 'timers and questions not checked', color: 'warning' }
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

const pointsText = (n = 0) => (n > 0 ? `${count(n)} pts` : '')

export const register: Register = on => {
  on('session.state', async ($, e, next) => {
    if (e.status === 'idle') ended = await $.clock.now()
    await update($, doing, () => e.status)
    // What was known belongs to the reply before; the next tick reads the note again.
    await update($, snap, v => ({ ...v, note: { state: 'checking', words: '' } }))
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    const u = e.usage
    if (u) {
      try {
        const at = await $.clock.now()
        const d = new Date(at)
        const folder = (await $.session.repo())?.root ?? (await $.session.root())
        const line = JSON.stringify({
          t: Math.floor(at / 1000), s: await $.session.id(), p: folder.replace(/\/+$/, '').split('/').pop(), m: u.model,
          i: u.input_tokens, o: u.output_tokens, w: u.cache_creation_input_tokens, h: u.ephemeral_1h_input_tokens ?? 0,
          r: u.cache_read_input_tokens,
        })
        const home = (await $.env.get('HOME')) ?? ''
        await $.process.run(['/bin/sh', '-c', APPEND, 'sh', `${home}/Library/Application Support/mtats/agents`,
          `usage-${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}.jsonl`], { stdin: line + '\n' })
      } catch {} // a turn is never held up or lost over its count
    }
    return next(e)
  })

  on('session.start', async ($, e, next) => {
    stopRoll?.()
    counted = { day: '', sig: '', total: 0, sessions: {} }
    // The day's score from its file, then the number on the line: it rolls up and never passes it.
    const tally = async (home: string) => {
      const d = new Date(await $.clock.now())
      const day = `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`
      const path = `${home}/Library/Application Support/mtats/agents/usage-${day}.jsonl`
      let sig = 'none'
      try {
        const stat = await $.fs.stat(path)
        sig = `${stat.size} ${stat.mtimeMs}`
      } catch {} // no turn yet today
      if (day === counted.day && sig === counted.sig) return
      let found: Score = { total: 0, sessions: {} }
      if (sig !== 'none') {
        try {
          found = scoreOf(await $.fs.read(path))
        } catch {
          return // the next tick tries again
        }
      }
      const before = counted
      counted = { day, sig, ...found }
      const to = found.total
      const isNewDay = before.day !== day
      // What this load finds first is no rise; a new day starts at 0.
      if (before.day === '') return void (await update($, score, () => ({ shown: to, gain: 0 })))
      if (isNewDay) await update($, score, () => ({ shown: 0, gain: 0 }))
      else if (to === before.total) return
      stopRoll?.()
      const now = await read($, score)
      if (to <= now.shown) return void (await update($, score, () => ({ shown: to, gain: 0 })))
      const from = now.shown
      const gain = now.gain + to - (isNewDay ? 0 : before.total)
      let step = 0
      const timer = $.clock.every(STEP_MS, async () => {
        step += 1
        const shown = step >= ROLL_STEPS ? to : from + Math.floor(((to - from) * step) / ROLL_STEPS)
        if (step >= GAIN_STEPS) timer.cancel()
        if (step <= ROLL_STEPS || step >= GAIN_STEPS) {
          await update($, score, () => ({ shown, gain: step >= GAIN_STEPS ? 0 : gain }))
        }
      })
      stopRoll = () => timer.cancel()
    }

    const tick = async () => {
      const home = (await $.env.get('HOME')) ?? ''
      await tally(home)
      let file: any = null
      let config: any = null
      let notes: any = null
      try {
        file = JSON.parse(await $.fs.read(`${home}/Library/Application Support/mtats/agents/agents.cache`))
      } catch {}
      try {
        config = JSON.parse(await $.fs.read(`${home}/.config/mtats/agent.json`))
      } catch {}
      try {
        notes = JSON.parse(await $.fs.read(`${home}/Library/Application Support/mtats/agents/notes.json`))
      } catch {}
      const helpers: Helper[] = (await $.agent.list())
        // One that ended its turn can still read as waiting, for as long as something of its own holds it.
        .filter((a: AgentInfo) => ['pending', 'running', 'waiting'].includes(a.status)
          && !['completed', 'failed', 'killed', 'paused'].includes(a.taskStatus))
        .map((a: AgentInfo) => ({
          id: a.id,
          name: (a.description || a.name || a.type).replace(/\s+/g, ' '),
          kind: kindName(a.type, config?.kinds ?? {}),
          model: modelName(a.model),
          startTime: a.startTime,
          tokens: a.tokenCount,
        }))
      const now = await $.clock.now()
      const id = await $.session.id()
      const sessions: Session[] | null = Array.isArray(file?.agents) ? file.agents : null
      // To the second, where the helper has it for this session; the status line says it to the hour.
      let resetsAt: number | undefined
      try {
        const own = JSON.parse(await $.fs.read(`${home}/Library/Application Support/mtats/agents/claude-${id}.json`))
        if (typeof own?.reading?.resetsAt === 'number') resetsAt = own.reading.resetsAt
      } catch {}
      const value: Snap = {
        now,
        id,
        top: firstLine(status),
        helpers,
        tasks: Math.max(0, tasks - helpers.length),
        sessions,
        points: counted.sessions,
        resetsAt,
        note: noteFor(notes, id, sessions?.find(a => a.id === id)?.replied, ended, now),
      }
      await update($, snap, () => value)
    }
    await tick()
    $.clock.every(5000, tick)
    try {
      await $.command.register({ name: 'mtats', description: 'Show or hide your other sessions under the prompt', immediate: true })
    } catch {} // the name is taken: Show and Hide still take a click
    return next(e)
  })

  // The keyboard's way to what a click on Show or Hide does.
  on('command.run', { command: 'mtats' }, async $ => {
    await update($, isOpen, v => !v)
    return { text: (await read($, isOpen)) ? 'Other sessions are shown.' : 'Other sessions are hidden.' }
  })

  on('ui.render', { component: 'StatusLine' }, async ($, e, next) => {
    status = e.props.text ?? ''
    const s = await read($, snap)
    const { value: mode = 'default' } = await $.state.get({ plugin: 'engine', key: 'mode' } as const)
    const { Box, Text } = $.ui.resolve(e)
    const line = status ? firstLine(status) : s.top
    const { shown, gain } = await read($, score)
    // One that has passed is of another week: then the status line's own words count.
    const left = s.resetsAt ? (s.resetsAt * 1000 - s.now) / 60000 : 0
    const top = topLine(line, mode, e.props.columns - 1, s.tasks, shown, gain, left > 0 ? left : undefined)
    const general = (
      <Text wrap="truncate">
        {top.map((p, i) => <Text key={String(i)} color={p.color} bold={p.bold} dimColor={p.dim}>{p.text}</Text>)}
      </Text>
    )
    // Somebody else's status line stays, with the mode under it.
    if (e.props.isManaged || (line && !isOurs(line))) return <Box flexDirection="column">{await next(e)}{general}</Box>
    return general
  })

  on('ui.render', { component: 'AgentRow' }, async ($, e, next) => {
    const { helpers } = await read($, snap)
    if (!helpers.slice(0, MAX_HELPERS).some(a => a.id === e.props.id)) return next(e)
    return next({ ...e, props: { ...e.props, isHidden: true } })
  })

  on('ui.render', { component: 'PromptHint' }, async ($, e, next) => {
    tasks = [...e.props.hint.matchAll(/(\d+) (?:background tasks?|shells?|monitors?)\b/g)].reduce((n, m) => n + Number(m[1]), 0)
    if (e.surface !== 'terminal') return next(e)
    const s = await read($, snap)
    const open = await read($, isOpen)
    const quietOpen = await read($, isQuietOpen)
    const { Box, Button, Text } = $.ui.resolve(e)
    const width = (e.viewport?.columns ?? 80) - 4
    const { value: mode = 'default' } = await $.state.get({ plugin: 'engine', key: 'mode' } as const)
    const covered = (LABELS[mode] ?? '').length

    const others = (s.sessions ?? []).filter(a => a.id !== s.id)
    const live = others.filter(a => groupOf(a) < 3)
    const active = live.filter(a => groupOf(a) < 2)
    const quiet = live.length - active.length
    const stopped = others.length - live.length
    const waiting = active.filter(a => groupOf(a) === 0)
    const since = (a: Session) => (a.started ? age(s.now - a.started * 1000) : '-')
    // Claude Code gives the lines under the prompt less than half the window and cuts the rest without a word.
    const room = Math.max(1, Math.floor((e.viewport?.rows ?? 40) / 2) - 8 - Math.min(s.helpers.length, MAX_HELPERS + 1))
    const all = quietOpen ? live : active
    const fold = quiet > 0 ? 1 : 0
    const listed = all.length + fold + (stopped ? 1 : 0) <= room ? all : all.slice(0, Math.max(1 - fold, room - 1 - fold))
    // Both lists share the first columns, wide enough together to clear what Claude Code draws at the left.
    const stateWidth = Math.min(26, Math.max(9, ...listed.map(a => saysOf(a, s.now).length)))

    const shown = s.helpers.slice(0, MAX_HELPERS)
    const lead = (state: string[], time: string[], model: string[]): Column[] => [
      { cells: state.map(x => cut(x, stateWidth).padEnd(stateWidth)) }, { cells: time.map(x => x.padStart(3)) }, { cells: model.map(x => cut(x, 10).padEnd(10)) }]
    const helperRows = table([
      ...lead(shown.map(() => 'working'), shown.map(a => age(s.now - a.startTime)), shown.map(a => a.model)),
      { name: true, cells: shown.map(a => a.name) },
      { drop: 2, cells: shown.map(a => a.kind) },
      { drop: 3, cells: shown.map(a => count(a.tokens)) },
    ], width - 3)
    const unlisted = [all.length > listed.length && `${all.length - listed.length} more`, stopped > 0 && `${stopped} stopped`]
      .filter(Boolean).join(', ')
    const otherRows = table([
      ...lead(listed.map(a => saysOf(a, s.now)), listed.map(since),
        listed.map(a => a.model ?? TOOLS[a.tool] ?? '-')),
      { name: true, cells: listed.map(a => a.name) },
      { drop: 3, cells: listed.map(a => pointsText(s.points?.[a.id])) },
    ], width - 3)

    const own = s.sessions?.find(a => a.id === s.id)
    // Until this load of the mod has seen the session change, the list says what it does.
    const now = (await read($, doing)) || (own && groupOf(own) < 2 ? (groupOf(own) ? 'busy' : 'waiting') : 'idle')
    const close = canClose(now, s.helpers.length, Math.max(0, tasks - s.helpers.length), s.note)
    const sign = `● ${close.text}`
    const rest = (close.why && `: ${close.why}`) + (own?.name ? ` · ${cut(own.name, 40)}` : '')
    const first = waiting[0]
    const summary = 'Other sessions'
    const counts = [active.length > waiting.length && `${active.length - waiting.length} working`, quiet > 0 && `${quiet} quiet`]
      .filter(Boolean).join(' · ') || (first ? '' : '0')
    let need = first ? `${waiting.length} need${waiting.length === 1 ? 's' : ''} you` : ''
    if (first && !open) need += `: ${cut(first.name, Math.max(8, width - summary.length - need.length - counts.length - 20))}, ${since(first)}`
    const tail = [need, counts].filter(Boolean).join(' · ')
    // The app brings the terminal tab of that session to the front.
    const jump = async (a: Session) => {
      const { exitCode } = await $.process.run(['/usr/bin/open', a.link ?? 'mtats://agent/' + a.id])
      if (exitCode !== 0) await $.ui.toast('mtats is not running, so it cannot open that session.')
    }
    // Claude Code's own /rename names the session and writes the title of its tab, in every terminal that takes one.
    const rename = async () => {
      if ((await $.prompt.read()).text.trim()) return $.ui.toast('Send or clear what you typed, then rename.')
      await $.prompt.fill({ text: `/rename ${own?.name ?? ''}` })
    }
    const wordStyle = (a: Session): Omit<Part, 'text'> =>
      groupOf(a) > 1 ? { dim: true } : groupOf(a) === 0 ? { color: 'warning', bold: true } : { color: 'success' }

    const otherRow = (a: Session, i: number) => {
      const [word, time, model, name, ...rest] = otherRows[i]!
      const style = wordStyle(a)
      const row = (
        <Text wrap="truncate">
          <Text color={style.color} bold={style.bold} dimColor={style.dim}>{word}</Text><Text dimColor>{time}{model}</Text>
          {name}<Text dimColor>{rest.join('')}</Text>
        </Text>
      )
      return (
        <Box paddingLeft={2} key={a.id}>
          <Button key={'open-' + a.id} plain label={a.name} onPress={() => jump(a)}>{row}</Button>
        </Box>
      )
    }
    const busy = listed.filter(a => groupOf(a) < 2).length

    return (
      <Box flexDirection="column" marginLeft={-covered}>
        <Box gap={1}>
          <Text wrap="truncate">{'This session · '}<Text color={close.color} bold={!!close.color} dimColor={!close.color}>{sign}</Text>{rest.padEnd(Math.max(0, covered - 15 - sign.length))}</Text>
          <Button key="rename" plain label="Rename this session and its tab" onPress={rename}><Text dimColor>✎</Text></Button>
        </Box>
        {shown.map((helper, i) => (
          <Box paddingLeft={2} key={helper.id}>
            <Button key={'helper-' + helper.id} plain label={helper.name} onPress={async () => { await $.ui.view({ agentId: helper.id }) }}>
              <Text wrap="truncate">
                <Text color="success">{helperRows[i]![0]}</Text><Text dimColor>{helperRows[i]!.slice(1, 3).join('')}</Text>
                {helperRows[i]![3]}<Text dimColor>{helperRows[i]!.slice(4).join('')}</Text>
              </Text>
            </Button>
          </Box>
        ))}
        {s.helpers.length > MAX_HELPERS && <Text dimColor>{`  and ${s.helpers.length - MAX_HELPERS} more`}</Text>}
        {others.length > 0 && (
          <Box gap={2}>
            <Text wrap="truncate">{summary}{tail ? ' · ' : ''}<Text color="warning" bold>{need}</Text>{need && counts ? ' · ' : ''}{counts}{' '.repeat(Math.max(0, covered - summary.length - (tail ? tail.length + 3 : 0)))}</Text>
            <Button key="others" label={open ? 'Hide' : 'Show'} onPress={() => update($, isOpen, v => !v)} />
          </Box>
        )}
        {open && listed.slice(0, busy).map(otherRow)}
        {open && quiet > 0 && (
          <Box paddingLeft={2}>
            <Button key="quiet" plain label={`${quiet} quiet`} onPress={() => update($, isQuietOpen, v => !v)} />
          </Box>
        )}
        {open && listed.slice(busy).map((a, i) => otherRow(a, busy + i))}
        {open && unlisted !== '' && <Text dimColor>{'  and ' + unlisted}</Text>}
      </Box>
    )
  })
}
