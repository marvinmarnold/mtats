// SPDX-License-Identifier: MIT
// The token score: a point for each token Claude writes, worth less when most of the spend goes on re-reading.
// The app computes the same number from the same day file, so the weights do not change here alone.
const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : 0)

export const pointsOf = (line: any) => {
  const o = num(line?.o)
  const w = num(line?.w)
  const h = Math.min(num(line?.h), w)
  const spend = num(line?.i) + 1.25 * (w - h) + 2 * h + 0.1 * num(line?.r) + 5 * o
  return spend > 0 ? o * ((5 * o) / spend) : 0
}

export type Score = { total: number; sessions: Record<string, number> }

// A line that does not parse, such as one still being written, counts nothing.
export const scoreOf = (text: string): Score => {
  let total = 0
  // No prototype: a session called "constructor" is a name like any other.
  const sessions: Record<string, number> = Object.create(null)
  for (const row of text.split('\n')) {
    try {
      const line = JSON.parse(row)
      const points = pointsOf(line)
      total += points
      if (typeof line?.s === 'string') sessions[line.s] = (sessions[line.s] ?? 0) + points
    } catch {}
  }
  for (const id in sessions) sessions[id] = Math.round(sessions[id]!)
  return { total: Math.round(total), sessions: { ...sessions } }
}

export const grouped = (n: number) => String(n).replace(/\B(?=(\d{3})+$)/g, ',')
