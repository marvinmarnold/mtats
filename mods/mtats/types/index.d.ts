export type Helper = { id: string; name: string; kind: string; model: string; startTime: number; tokens: number }

export type Session = {
  id: string
  name: string
  tool: string
  state: number
  live: boolean
  started?: number
}

export type Snap = {
  tick: number
  /** True while the band was on screen at the last tick: only then are Claude Code's own lines trimmed. */
  isUp: boolean
  now: number
  id: string
  top: string
  helpers: Helper[]
  /** Background tasks that are not helpers. */
  tasks: number
  /** Null where mtats has written no list. */
  sessions: Session[] | null
}

declare module 'claude-code' {
  interface PluginState {
    mtats: { snap: Snap; isOpen: boolean }
  }
}
