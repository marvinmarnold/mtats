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

/** What one or more turns wrote, and the parts of it that counted and that did not. */
export type Sum = { points: number; written: number; reread: number; store: number }

/** One day file, added up. */
export type Tally = Sum & {
  projects: Record<string, { points: number; written: number }>
  /** Lines with a session and a project. `open` is the first one's storing, whose cause an older file settles. */
  sessions: Record<string, Sum & { pause: number; p: string; first: number; last: number; open: { store: number; isMostlyStoring: boolean } }>
  /** Points of every line with a session, by its id. */
  ids: Record<string, number>
  /** The last turn that wrote something. */
  turn: Sum | null
}

export type Loss = 'reread' | 'store' | 'start' | 'pause'
/** Percent counted, lost to re-reading, lost to storing. */
export type Split = [number, number, number]
export type Row = { id: string; name: string; points: number; written: number; percent: number }
export type Cause = { cause: Loss; percent: number; id: string | null; name: string | null }
export type Rows = { sessions: Row[]; projects: Row[]; days: Row[] }

/** Everything the score pane and the card print. */
export type Board = {
  today: string
  /** Whether any day file exists. */
  hasFile: boolean
  /** Whether the older day files have been read. */
  isRead: boolean
  isFirstDay: boolean
  dayCount: number
  score: number
  written: number
  split: Split
  /** Percent counted over the six days before today. */
  usual: number | null
  last: { points: number; written: number; split: Split } | null
  causes: Cause[]
  tips: Cause[]
  most: Rows
  share: Rows
}

/** goal.json: one sentence, the projects that serve it, and what each project's thread is toward. */
export type Goal = { goal: string; projects: string[]; lines: Record<string, string> }

export type Snap = {
  now: number
  id: string
  top: string
  /** The folder this session runs in, with ~ for the home folder. */
  cwd?: string
  /** A version of the mod on disk that is newer than the running one. */
  newer?: string
  helpers: Helper[]
  /** Background tasks that are not helpers. */
  tasks: number
  /** Null where mtats has written no list. */
  sessions: Session[] | null
  note: Note | null
  /** Today's points of each session that finished a turn today, by its id. */
  points?: Record<string, number>
  /** The person's goal; empty where none is set. */
  goal?: Goal
  /** Sessions of today that no list holds, by project. */
  ended?: Record<string, number>
  /** When the week resets, in seconds since 1970. */
  resetsAt?: number
}

declare module 'claude-code' {
  interface PluginState {
    mtats: { moving: Moving; snap: Snap; isOpen: boolean; isQuietOpen: boolean; label: string; glowing: boolean; from: number; score: { shown: number; gain: number; wrote?: number }; board: { view: Board; copied: { isCopied: boolean; card: string } | null } | null; doing: '' | 'busy' | 'waiting' | 'idle' }
  }
}
