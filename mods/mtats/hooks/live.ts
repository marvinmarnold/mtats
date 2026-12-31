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

/** Processor seconds used so far, and the parent, of every process: `ps -axo pid=,ppid=,time=`. */
export type Processes = Map<number, { parent: number; seconds: number }>
export const processesOf = (text: string): Processes => {
  const all: Processes = new Map()
  for (const row of text.split('\n')) {
    const [pid, parent, time] = row.trim().split(/\s+/)
    if (!time) continue
    const seconds = time.split(':').reduce((sum, part) => sum * 60 + Number(part), 0)
    if (Number.isFinite(seconds)) all.set(Number(pid), { parent: Number(parent), seconds })
  }
  return all
}

/** Percent of one core that a process and all below it used between two readings. */
export const percentOf = (before: Processes, after: Processes, root: number, elapsed: number) => {
  if (!after.has(root) || elapsed <= 0) return 0
  const below = new Map<number, number[]>()
  for (const [pid, p] of after) below.set(p.parent, [...(below.get(p.parent) ?? []), pid])
  const tree = [root]
  for (let i = 0; i < tree.length && i < after.size; i++) tree.push(...(below.get(tree[i]!) ?? []))
  const used = tree.reduce((sum, pid) => sum + Math.max(0, after.get(pid)!.seconds - (before.get(pid)?.seconds ?? 0)), 0)
  return Math.round((used * 100_000) / elapsed)
}

export const tokensText = (n: number) => (n >= 1000 ? (n / 1000).toFixed(1) + 'k' : String(n))

export const since = (ms: number) => (ms < 60_000 ? `${Math.max(1, Math.floor(ms / 1000))}s` : `${Math.floor(ms / 60_000)}m`)
