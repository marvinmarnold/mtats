export type Helper = { id: string; name: string; kind: string; model: string; startTime: number; tokens: number }

export type Session = {
  id: string
  name: string
  tool: string
  state: number
  live: boolean
  started?: number
  model?: string
  tokens?: number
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
  helpers: Helper[]
  /** Background tasks that are not helpers. */
  tasks: number
  /** Null where mtats has written no list. */
  sessions: Session[] | null
  note: Note | null
  /** Today's points of each session that finished a turn today, by its id. */
  points?: Record<string, number>
  /** When the week resets, in seconds since 1970. */
  resetsAt?: number
}

declare module 'claude-code' {
  interface PluginState {
    mtats: { snap: Snap; isOpen: boolean; isQuietOpen: boolean; score: { shown: number; gain: number }; doing: '' | 'busy' | 'waiting' | 'idle' }
  }
}
