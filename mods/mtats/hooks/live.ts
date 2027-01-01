// SPDX-License-Identifier: MIT
// What moves right now: the tokens of the turn each session is in, and the processor its processes use.
// A session counts its own and writes a small file with them; the others read it. Counts only, never text.

/** Tokens written in the current turn, and when tokens last moved, in milliseconds (0 for never). */
export type Beat = { out: number; moved: number }

// Moving means tokens moved this recently.
export const MOVING_MS = 10_000
export const isMoving = (beat: Beat | null | undefined, now: number) => !!beat?.moved && now - beat.moved < MOVING_MS

// Above what a session at rest uses, status line and all: measured at 0.4 to 6 percent.
export const RUNNING_CPU = 10

const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : 0)

/** A file that cannot be made sense of counts nothing. */
export const beatOf = (text: string): Beat => {
  try {
    const file = JSON.parse(text)
    return { out: num(file?.out), moved: num(file?.moved) }
  } catch {
    return { out: 0, moved: 0 }
  }
}

// The number on screen climbs to the measured one and never passes it.
export const toward = (shown: number | undefined, out: number) =>
  shown === undefined || shown >= out ? out : Math.min(out, shown + Math.ceil((out - shown) / 3))

// What a row says of a process: its name and, for a few tools, their subcommand. Never more of the command line,
// which can hold secrets.
const SUBCOMMANDS = /^(gh|git|npm|pnpm|swift|cargo|nix|make|docker|heavy)$/
const nameOf = (words: string[]) => {
  const base = (w = '') => w.slice(w.lastIndexOf('/') + 1)
  let [first, ...rest] = words
  let name = base(first).replace(/^-/, '')
  // An interpreter says little; the script it runs says which.
  if (/^(python[\d.]*|node|ruby|perl)$/i.test(name) && rest[0] && !rest[0].startsWith('-')) {
    name = base(rest[0])
    rest = rest.slice(1)
  }
  if (!/^[\w.+-]{1,24}$/.test(name)) return 'a command'
  if (!SUBCOMMANDS.test(name)) return name
  const sub: string[] = []
  for (const w of rest.slice(0, 2)) {
    if (!/^[a-z][a-z-]{1,11}$/.test(w)) break
    sub.push(w)
  }
  return [name, ...sub].join(' ')
}

// These wait for something without using the processor, and are not stuck for it.
const WAITERS = /^(gh|sleep|caffeinate|ssh|scp|rsync|curl|wget|watch|fswatch|inotifywait|nc|notarytool|heavy)$/

/** What a command line says about a process. `ps` is asked for it only where a session's commands are. */
export type Facts = { name: string; isShell: boolean; isCommand: boolean; isWaiter: boolean }
export type Process = Facts & {
  parent: number
  /** Processor seconds used so far, and seconds since it started. */
  seconds: number
  age: number
  /** The kernel's own short name, which changes when a process becomes another program. */
  short: string
}
export type Processes = Map<number, Process>
/** `age` is that of the last look: a process younger than that under the same number is another one. */
export type Known = Map<number, Facts & { short: string; age: number }>

const factsOf = (words: string[], line: string): Facts => {
  const program = words[0]!.slice(words[0]!.lastIndexOf('/') + 1).replace(/^-/, '')
  const isShell = /^(zsh|bash|sh)$/.test(program)
  const name = nameOf(words)
  return {
    name, isShell,
    // A shell that Claude Code started for a command.
    isCommand: isShell && words[1] === '-c' && /shell-snapshots|BASH_VERSINFO/.test(line),
    isWaiter: WAITERS.test(name.split(' ')[0]!) || (name === 'tail' && words.some(w => /^-[a-zA-Z]*[fF]/.test(w))),
  }
}

// `[[days-]hours:]minutes:seconds`, as `ps` writes both the time used and the time since the start.
const secondsOf = (time: string) => {
  const [days, clock] = time.includes('-') ? time.split('-') : ['0', time]
  return Number(days) * 86_400 + clock!.split(':').reduce((sum, part) => sum * 60 + Number(part), 0)
}

/** Every process, from `ps -axo pid=,ppid=,etime=,time=,ucomm=`, with what is already known of its command line. */
export const processesOf = (text: string, known?: Known): Processes => {
  const all: Processes = new Map()
  // Without its command line all there is to say of a process follows from its short name: worked out once for each.
  const named = new Map<string, Facts>()
  for (const row of text.split('\n')) {
    const [pid, parent, since, time, ...words] = row.trim().split(/\s+/)
    if (!words.length) continue
    const seconds = secondsOf(time!)
    const age = secondsOf(since!)
    if (![seconds, age, Number(pid), Number(parent)].every(Number.isFinite)) continue
    const short = words.join(' ')
    const was = known?.get(Number(pid))
    const isSame = was?.short === short && age >= was.age
    if (was) isSame ? (was.age = age) : known!.delete(Number(pid))
    let facts: Facts | undefined = isSame ? was : undefined
    // More than one word can be a command line, and then each row is its own.
    facts ??= words.length > 1 ? factsOf(words, row) : named.get(short)
    if (!facts) named.set(short, (facts = factsOf(words, row)))
    all.set(Number(pid), { ...facts, parent: Number(parent), seconds, age, short })
  }
  return all
}

// Made once for each reading of `ps`, however many sessions ask. Appending in place: the first process has hundreds.
const families = new WeakMap<Processes, Map<number, number[]>>()
const childrenOf = (all: Processes) => {
  let below = families.get(all)
  if (below) return below
  families.set(all, (below = new Map()))
  for (const [pid, p] of all) {
    const list = below.get(p.parent)
    if (list) list.push(pid)
    else below.set(p.parent, [pid])
  }
  for (const list of below.values()) list.sort((a, b) => a - b)
  return below
}

const treeOf = (below: Map<number, number[]>, root: number) => {
  const tree = [root]
  for (let i = 0; i < tree.length && tree.length <= 10_000; i++) tree.push(...(below.get(tree[i]!) ?? []))
  return tree
}

/** The processes in the commands under these sessions whose command line has not been read yet. */
export const unread = (all: Processes, roots: number[], known: Known) => {
  const below = childrenOf(all)
  return roots.flatMap(root => (below.get(root) ?? []).filter(pid => all.get(pid)!.isShell).flatMap(pid => treeOf(below, pid)))
    .filter(pid => known.get(pid)?.short !== all.get(pid)!.short)
}

// A command line is worth a second `ps` once its process has lived this long; most are gone before.
export const WORTH_ASKING = 3

/** Keeps what `ps -ww -o pid=,command= -p …` says, as facts alone: a command line can hold secrets. */
export const learn = (text: string, all: Processes, known: Known) => {
  for (const row of text.split('\n')) {
    const [pid, ...words] = row.trim().split(/\s+/)
    const p = all.get(Number(pid))
    if (p && words.length) known.set(Number(pid), { ...factsOf(words, row), short: p.short, age: p.age })
  }
}

/** Forgets the processes that are gone. */
export const forget = (all: Processes, known: Known) => {
  for (const pid of known.keys()) if (!all.has(pid)) known.delete(pid)
}

/** What a session's background commands are doing: something to wait for, or probably nothing any more. */
export type Command = { kind: 'waiting' | 'stuck'; name: string; age: number }

const STUCK_AFTER = 600
export const commandOf = (all: Processes, root: number): Command | undefined => {
  const below = childrenOf(all)
  const found = (below.get(root) ?? []).filter(pid => all.get(pid)!.isCommand).map(pid => {
    const tree = treeOf(below, pid).map(p => all.get(p)!)
    const waiter = tree.find(p => p.isWaiter)
    const used = tree.reduce((sum, p) => sum + p.seconds, 0)
    const age = tree[0]!.age
    return {
      name: (waiter ?? tree.find(p => !p.isShell) ?? { name: 'a shell command' }).name,
      age,
      isWaiter: !!waiter,
      isStuck: !waiter && age > STUCK_AFTER && used < 1,
    }
  }).sort((a, b) => b.age - a.age)
  if (!found.length) return
  // Stuck only when every one of them is: one that may still end is something to wait for.
  const alive = found.filter(c => !c.isStuck)
  const one = alive.find(c => c.isWaiter) ?? alive[0] ?? found[0]!
  return { kind: alive.length ? 'waiting' : 'stuck', name: one.name, age: one.age }
}

/** Percent of one core that a process and all below it used between two readings. */
export const percentOf = (before: Processes, after: Processes, root: number, elapsed: number) => {
  if (!after.has(root) || elapsed <= 0) return 0
  const tree = treeOf(childrenOf(after), root)
  const used = tree.reduce((sum, pid) => sum + Math.max(0, after.get(pid)!.seconds - (before.get(pid)?.seconds ?? 0)), 0)
  return Math.round((used * 100_000) / elapsed)
}

export const tokensText = (n: number) => (n >= 1000 ? (n / 1000).toFixed(1) + 'k' : String(n))

// Whole minutes: a count of seconds would ask for a redraw each second.
export const since = (ms: number) => {
  const m = Math.floor(ms / 60_000)
  return m < 1 ? '<1m' : m < 120 ? `${m}m` : `${Math.floor(m / 60)}h`
}

// A percent that only wavers is not worth a redraw.
export const steady = (was: number | undefined, now: number) =>
  was !== undefined && Math.abs(now - was) < 3 && now >= RUNNING_CPU === was >= RUNNING_CPU && now >= 1 === was >= 1 ? was : now
