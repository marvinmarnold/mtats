// SPDX-License-Identifier: MIT
// The token score: a point for each token Claude writes, worth less when more of a turn goes on re-reading.
// The app computes the same numbers from the same day files, so neither the weights nor the rules change here alone.
import type { Board, Loss, Row, Split, Tally } from '../types'

const num = (v: unknown) => (typeof v === 'number' && v >= 0 && v <= 1e12 ? v : 0)

// The points of a turn and the two parts of what it wrote that did not count; the three add up to what it wrote.
const partsOf = (line: any) => {
  const o = num(line?.o)
  const w = num(line?.w)
  const h = Math.min(num(line?.h), w)
  const writing = 5 * o
  const reading = 0.1 * num(line?.r)
  const storing = num(line?.i) + 1.25 * (w - h) + 2 * h
  const all = writing + reading + storing
  if (!(all > 0)) return { points: 0, written: 0, reread: 0, store: 0, isMostlyStoring: false }
  return {
    points: o * (writing / all), written: o, reread: o * (reading / all), store: o * (storing / all),
    isMostlyStoring: storing > reading,
  }
}

export const pointsOf = (line: any) => partsOf(line).points

const PAUSE_S = 3600
const nameOf = (v: unknown) => (typeof v === 'string' && v !== '' ? v : undefined)
// No prototype: a session called "constructor" is a name like any other.
const bare = <T>(): Record<string, T> => Object.create(null)

// One day file. A line counts once it ends in a newline and holds an object.
export const tally = (text: string): Tally => {
  const day: Tally = { points: 0, written: 0, reread: 0, store: 0, projects: bare(), sessions: bare(), ids: bare(), turn: null }
  for (const row of text.split('\n').slice(0, -1)) {
    let line: any
    try {
      line = JSON.parse(row)
    } catch {
      continue
    }
    if (!line || typeof line !== 'object' || Array.isArray(line)) continue
    const { points, written, reread, store, isMostlyStoring } = partsOf(line)
    day.points += points
    day.written += written
    day.reread += reread
    day.store += store
    if (written > 0) day.turn = { points, written, reread, store }
    if (typeof line.s === 'string') day.ids[line.s] = (day.ids[line.s] ?? 0) + points
    const s = nameOf(line.s)
    const p = nameOf(line.p)
    if (!s || !p) continue
    const project = (day.projects[p] ??= { points: 0, written: 0 })
    project.points += points
    project.written += written
    const t = num(line.t)
    let session = day.sessions[s]
    if (!session) {
      // Whether its first turn here started the session or came back to it, only an older file can say.
      session = day.sessions[s] = { points: 0, written: 0, reread: 0, store: 0, pause: 0, p, first: t, last: t, open: { store, isMostlyStoring } }
    } else if (t - session.last >= PAUSE_S && isMostlyStoring) session.pause += store
    else session.store += store
    session.points += points
    session.written += written
    session.reread += reread
    session.last = t
  }
  return day
}

export type Score = { total: number; sessions: Record<string, number> }

export const scoreFrom = (day: Tally): Score => ({
  total: Math.round(day.points),
  sessions: Object.fromEntries(Object.entries(day.ids).map(([id, n]) => [id, Math.round(n)])),
})
export const scoreOf = (text: string): Score => scoreFrom(tally(text))

export const grouped = (n: number) => String(n).replace(/\B(?=(\d{3})+$)/g, ',')
// Cut, not rounded, as the app's.
export const short = (n: number) => {
  const v = Math.floor(n)
  if (v < 1000) return String(v)
  if (v < 1_000_000) return `${Math.floor(v / 1000)}.${Math.floor((v % 1000) / 100)}k`
  return `${Math.floor(v / 1_000_000)}.${String(Math.floor((v % 1_000_000) / 1000)).padStart(3, '0')}M`
}

export const percentOfWritten = (part: number, written: number) => (written > 0 ? Math.round((100 * part) / written) : 0)
const splitOf = (points: number, reread: number, written: number): Split => {
  if (!(written > 0)) return [0, 0, 0]
  const counted = percentOfWritten(points, written)
  const reading = Math.min(percentOfWritten(reread, written), 100 - counted)
  return [counted, reading, 100 - counted - reading]
}

const two = (n: number) => String(n).padStart(2, '0')
export const dayName = (d: Date) => `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`
// Built from its three parts: a date read from its text is midnight elsewhere.
const dateOf = (day: string) => {
  const [y = 0, m = 1, d = 1] = day.split('-').map(Number)
  return new Date(y, m - 1, d)
}
export const daysBefore = (day: string, n: number) => {
  const d = dateOf(day)
  d.setDate(d.getDate() - n)
  return dayName(d)
}
const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
const dayLabel = (day: string) => {
  const d = dateOf(day)
  return `${WEEKDAYS[d.getDay()]} ${d.getDate()} ${MONTHS[d.getMonth()]}`
}

// How far back the boards go, today included.
export const BOARD_DAYS = 30
const WEEK_DAYS = 7
/** What a day, a project or a session must have written to be judged by its share, and a day to get tips. */
export const BAR = 20_000
const WORTH_A_TIP = 0.05
const LOSSES: Loss[] = ['reread', 'store', 'start', 'pause']

// A terminal gives emoji and East Asian characters two columns, and marks and joiners none of their own.
const WIDE = /^[\u1100-\u115f\u2e80-\u303e\u3041-\u33ff\u3400-\u4dbf\u4e00-\u9fff\ua000-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe4f\uff00-\uff60\uffe0-\uffe6\u{20000}-\u{3fffd}\p{Emoji_Presentation}]/u
// Each character with the marks that ride on it. A sequence of joined emoji counts long, which cuts early.
const lettersOf = (s: string) => (s.match(/[^][\p{M}\u200b-\u200f]*/gu) ?? [])
  .map(text => ({ text, wide: text.includes('\ufe0f') || WIDE.test(text) ? 2 : /^[\p{M}\u200b-\u200f]/u.test(text) ? 0 : 1 }))

export const columns = (s: string) => lettersOf(s).reduce((n, l) => n + l.wide, 0)
export const pad = (s: string, n: number) => s + ' '.repeat(Math.max(0, n - columns(s)))

export const cut = (s: string, n: number) => {
  if (columns(s) <= n) return s
  const take = (letters: { text: string; wide: number }[], room: number) => {
    const kept: string[] = []
    for (const l of letters) {
      if ((room -= l.wide) < 0) break
      kept.push(l.text)
    }
    return kept
  }
  const letters = lettersOf(s)
  const head = take(letters, Math.ceil((n - 1) / 2)).join('')
  return head + '…' + take(letters.reverse(), n - 1 - columns(head)).reverse().join('')
}

// Without control or direction characters, as the app drops them.
const clean = (s: string) => s.replace(/[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/g, '')

type Entry = { id: string; name: string; points: number; written: number }
const rowOf = (e: Entry): Row => ({ ...e, percent: percentOfWritten(e.points, e.written), points: Math.round(e.points) })
const ranked = (entries: Entry[], tie: (a: Row, b: Row) => number) => {
  const wrote = entries.filter(e => e.written > 0)
  return {
    most: wrote.map(rowOf).sort((a, b) => b.points - a.points || b.percent - a.percent || tie(a, b)),
    share: wrote.filter(e => e.written >= BAR).map(rowOf).sort((a, b) => b.percent - a.percent || b.points - a.points || tie(a, b)),
  }
}
const byName = (a: Row, b: Row) => a.name.localeCompare(b.name)
const byDay = (a: Row, b: Row) => a.id.localeCompare(b.id)

/**
 * Every number the pane and the card print. `days` holds today's file and the older ones read, by date;
 * `names` those of the session list, or null where there is none.
 */
export const boardOf = (days: Record<string, Tally>, today: string, names: Record<string, string> | null,
  { isRead = true, hasFile = Object.keys(days).length > 0, hasOlder = false } = {}): Board => {
  const from = daysBefore(today, BOARD_DAYS - 1)
  const window = Object.keys(days).filter(d => d >= from && d <= today).sort()
  const older = window.filter(d => d < today).reverse()
  const now = days[today]
  const written = now?.written ?? 0

  // Each session of today, its first turn's storing now put under its cause.
  const sessions = Object.entries(now?.sessions ?? {}).map(([id, s]) => {
    const before = older.map(d => days[d]!.sessions[id]).find(Boolean)
    const cause: Loss = !before ? (older.length ? 'start' : 'store')
      : s.first - before.last >= PAUSE_S && s.open.isMostlyStoring ? 'pause' : 'store'
    const lost: Record<Loss, number> = { reread: s.reread, store: s.store, start: 0, pause: s.pause }
    lost[cause] += s.open.store
    return { id, s, lost }
  })
  const total = (cause: Loss) => sessions.reduce((n, x) => n + x.lost[cause], 0)
  const start = total('start')
  const pause = total('pause')
  // A line of no session lost to re-reading and storing like any other.
  const lost: Record<Loss, number> = { reread: now?.reread ?? 0, start, pause, store: Math.max(0, (now?.store ?? 0) - start - pause) }

  // The list's name; a session that has left it goes by its project.
  const labels = sessions.map(({ id, s }) => {
    const listed = names && Object.hasOwn(names, id) ? clean(names[id]!) : ''
    const project = clean(s.p)
    return listed || (names ? `${project}, ended` : project)
  })
  const named = sessions.map(({ id, s }, i): Entry => {
    const label = labels[i]!
    const isShared = labels.some((other, j) => j !== i && other === label)
    const at = new Date(s.first * 1000)
    const name = isShared ? `${label.replace(/, ended$/, '')} ${two(at.getHours())}:${two(at.getMinutes())}` : label
    return { id, name, points: s.points, written: s.written }
  })
  const labelOf = (id: string) => named.find(e => e.id === id)?.name ?? null

  const causes = LOSSES.map(cause => {
    const most = sessions.reduce<{ id: string; n: number } | null>(
      (best, x) => (x.lost[cause] > (best?.n ?? 0) ? { id: x.id, n: x.lost[cause] } : best), null)
    return { cause, lost: lost[cause], percent: percentOfWritten(lost[cause], written), id: most?.id ?? null, name: most ? labelOf(most.id) : null }
  }).sort((a, b) => b.lost - a.lost || LOSSES.indexOf(a.cause) - LOSSES.indexOf(b.cause))
  const tips = isRead && written >= BAR ? causes.filter(c => c.lost >= WORTH_A_TIP * written).slice(0, 2) : []

  // Ties between two of one name are settled before a time is added to it.
  const base = new Map(named.map((e, i) => [e.id, labels[i]!]))
  const bySession = ranked(named, (a, b) => base.get(a.id)!.localeCompare(base.get(b.id)!) || (a.id < b.id ? -1 : 1))

  const projects = bare<Entry>()
  for (const d of window) {
    if (d < daysBefore(today, WEEK_DAYS - 1)) continue
    for (const [p, sum] of Object.entries(days[d]!.projects)) {
      const entry = (projects[p] ??= { id: p, name: clean(p), points: 0, written: 0 })
      entry.points += sum.points
      entry.written += sum.written
    }
  }
  const byProject = ranked(isRead ? Object.values(projects) : [], byName)
  const byDate = ranked(isRead ? window.map(d => ({ id: d, name: d === today ? 'Today' : dayLabel(d), points: days[d]!.points, written: days[d]!.written })) : [], byDay)

  const week = older.filter(d => d >= daysBefore(today, WEEK_DAYS - 1))
  const before = week.reduce((n, d) => ({ points: n.points + days[d]!.points, written: n.written + days[d]!.written }), { points: 0, written: 0 })
  const first = older.at(-1)
  const turn = now?.turn

  return {
    today,
    hasFile,
    isRead,
    isFirstDay: isRead && !first && !hasOlder,
    dayCount: first ? Math.round((dateOf(today).getTime() - dateOf(first).getTime()) / 86_400_000) + 1 : hasOlder ? BOARD_DAYS : 1,
    score: Math.round(now?.points ?? 0),
    written,
    split: splitOf(now?.points ?? 0, lost.reread, written),
    usual: isRead && before.written > 0 ? percentOfWritten(before.points, before.written) : null,
    last: turn ? { points: Math.round(turn.points), written: turn.written, split: splitOf(turn.points, turn.reread, turn.written) } : null,
    causes: causes.map(({ lost: _, ...c }) => c),
    tips: tips.map(({ lost: _, ...c }) => c),
    most: { sessions: bySession.most, projects: byProject.most, days: byDate.most },
    share: { sessions: bySession.share, projects: byProject.share, days: byDate.share },
  }
}

/** What `Copy card` puts on the clipboard: numbers only, no name of a session, a project or a folder. */
export const cardOf = (board: Board) => {
  const [counted, reading, storing] = board.split
  const full = Math.round(counted / 10)
  const most = board.most.days[0]
  const best = board.share.days[0]
  return [
    `My token score today: ${grouped(board.score)}`,
    `${'█'.repeat(full)}${'░'.repeat(10 - full)} ${counted}% counted`,
    `My coding agent wrote ${short(board.written)} tokens. Re-reading took ${reading}%, storing context ${storing}%.`,
    ...(most && board.most.days.some(d => d.id !== board.today) ? [`Last ${board.dayCount} days: best day ${grouped(most.points)}${best ? `, best share ${best.percent}%` : ''}`] : []),
    'mtats.app',
  ].join('\n')
}
