/** What moves right now, as drawn. */
export type Moving = {
  now: number
  /** Turns over at each redraw while something moves. */
  beat: number
  /** Each other session's tokens of its turn, from its live file; null where it writes none. */
  others: Record<string, { out: number; moved: number } | null>
  helpers: Record<string, { out: number; moved: number }>
  /** Percent of one core, the processes of a session together. */
  cpu: Record<string, number>
  shown: Record<string, number>
  /** Claude Code's own word on each session, and since when in seconds. */
  states: Record<string, { status: string; since: number }>
  commands: Record<string, { kind: 'waiting' | 'stuck'; name: string; age: number }>
  notes: Record<string, Note | null>
}

export type Helper = { id: string; name: string; kind: string; model: string; startTime: number; tokens: number; held?: boolean }

export type Session = {
  id: string
  name: string
  tool: string
  state: number
  live: boolean
  started?: number
  model?: string
  tokens?: number
  pid?: number
  cwd?: string
  /** Background work of its own still under way, as the list counts it. */
  subtasks?: number
  /** Signed, so that the app opens it without asking. */
  link?: string
  /** What both lists print, from the helper: needs you, working, quiet or stopped (0 to 3) and the words. */
  group?: number
  says?: string
  /** When a session at its prompt last replied, in seconds since 1970. */
  replied?: number
}

/** What this session still waits for: done, open, waiting, watching, or checking until that is known. */
export type Note = { state: string; words: string }

export type Snap = {
  now: number
  id: string
  top: string
  /** The folder this session runs in, with ~ for the home folder. */
  cwd?: string
  helpers: Helper[]
  /** Background tasks that are not helpers. */
  tasks: number
  /** Null where mtats has written no list. */
  sessions: Session[] | null
  /** Background sessions mtats leaves out of them for having no process. */
  unrun?: number
  note: Note | null
  /** Today's points of each session that finished a turn today, by its id. */
  points?: Record<string, number>
  /** When the week resets, in seconds since 1970. */
  resetsAt?: number
}

declare module 'claude-code' {
  interface PluginState {
    mtats: { moving: Moving; snap: Snap; isOpen: boolean; isQuietOpen: boolean; glowing: boolean; from: number; score: { shown: number; gain: number }; doing: '' | 'busy' | 'waiting' | 'idle' }
  }
}
