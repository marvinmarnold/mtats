// SPDX-License-Identifier: MIT
// The person's one goal and the threads under it: the sessions of one folder are a thread. The app reads the same
// goal.json and orders the threads by the same rules (Sources/AgentsCore/Goal.swift). No model is asked.
import type { Goal } from '../types'
export type { Goal }
/** One session as a thread counts it. `waits` is "needs you". Given in the list's order. */
export type Member = { folder: string; name: string; waits: boolean; working: boolean }
export type Thread = { folder: string; line: string; waiting: number; working: number; idle: number; ended: number; belongs: boolean }

const MAX_THREADS = 6

// Nothing of a sentence or a folder name may move the cursor or turn the line around.
export const clean = (v: unknown, max = 120) =>
  typeof v !== 'string' ? '' : [...v.replace(/[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/g, ' ').trim()].slice(0, max).join('')

// As the app names a folder: the home folder is ~, and a long name is cut.
export const folderOf = (cwd: string | undefined, home = '') => {
  const path = (cwd ?? '').replace(/\/+$/, '')
  return path === '~' || (home && path === home.replace(/\/+$/, '')) ? '~' : [...(path.split('/').pop() || '?')].slice(0, 40).join('')
}

export const parseGoal = (text: string): Goal => {
  let raw: any
  try {
    raw = JSON.parse(text)
  } catch {}
  const lines: Record<string, string> = Object.create(null)
  if (raw?.lines && typeof raw.lines === 'object') {
    for (const [k, v] of Object.entries(raw.lines)) if (clean(v)) lines[k] = clean(v)
  }
  const projects = Array.isArray(raw?.projects) ? raw.projects.map((p: unknown) => clean(p)).filter(Boolean) : []
  return { goal: clean(raw?.goal), projects, lines }
}

export const belongs = (g: Goal, folder: string) => !g.projects.length || g.projects.includes(folder)

export const nextOf = (g: Goal, members: Member[]) => {
  const waiting = members.filter(m => m.waits)
  const first = waiting.find(m => belongs(g, m.folder)) ?? waiting[0]
  return first && { ...first, off: !belongs(g, first.folder) }
}

export const nextText = (g: Goal, members: Member[]) => {
  const n = nextOf(g, members)
  return n ? `${n.name} in ${n.folder} needs you${n.off ? ' (off goal)' : ''}` : ''
}

export const threadsOf = (g: Goal, members: Member[], ended: Record<string, number> = {}): Thread[] => {
  const all = new Map<string, Member[]>()
  for (const m of members) all.set(m.folder, [...(all.get(m.folder) ?? []), m])
  return [...all].map(([folder, own]) => ({
    folder,
    line: g.lines[folder] ?? own[0]!.name,
    waiting: own.filter(m => m.waits).length,
    working: own.filter(m => m.working).length,
    idle: own.filter(m => !m.waits && !m.working).length,
    ended: ended[folder] ?? 0,
    belongs: belongs(g, folder),
  }))
    .sort((a, b) => Number(b.belongs) - Number(a.belongs) || Number(b.waiting > 0) - Number(a.waiting > 0) || (a.folder < b.folder ? -1 : a.folder > b.folder ? 1 : 0))
    .slice(0, MAX_THREADS)
}

export const threadText = (t: Thread) =>
  [t.belongs ? '' : 'off goal', clean(t.line, 60), t.waiting ? `${t.waiting} wait${t.waiting === 1 ? 's' : ''}` : '',
    t.working ? `${t.working} working` : '', t.idle ? `${t.idle} idle` : '', t.ended ? `${t.ended} ended today` : ''].filter(Boolean).join(' · ')

const USAGE = '/mtats goal <sentence> sets it; clear removes it; focus <project>… (or all) says which projects serve it; here <sentence> says what this project is toward.'

/** What `/mtats goal …` changes: the new file's content, or nothing to write, and what is said back. */
export const command = (was: Goal, args: string, folder: string): { next?: Goal; say: string } => {
  const text = args.trim()
  const [word = '', ...rest] = text.split(/\s+/)
  if (!text) return { say: was.goal ? `Goal: ${was.goal}. Projects: ${was.projects.join(', ') || 'all'}.` : `No goal set. ${USAGE}` }
  if (text === 'clear') return { next: { goal: '', projects: [], lines: was.lines }, say: 'The goal is removed.' }
  if (word === 'focus') {
    if (!rest.length) return { say: USAGE }
    const projects = rest.length === 1 && rest[0] === 'all' ? [] : rest.map(p => clean(p)).filter(Boolean)
    return { next: { ...was, projects }, say: `Projects of the goal: ${projects.join(', ') || 'all'}.` }
  }
  if (word === 'here') {
    const line = clean(rest.join(' '))
    const lines = Object.assign(Object.create(null), was.lines)
    if (line) lines[folder] = line
    else delete lines[folder]
    return { next: { ...was, lines }, say: line ? `${folder}: ${line}` : `${folder} goes by its session's name again.` }
  }
  const goal = clean(text)
  if (!goal) return { say: USAGE }
  // A goal starts with the project it was set in, so that others stand out; a changed one keeps what was said.
  const projects = was.goal ? was.projects : [folder]
  return { next: { goal, projects, lines: was.lines }, say: `Goal: ${goal}. Projects: ${projects.join(', ') || 'all'}.` }
}
