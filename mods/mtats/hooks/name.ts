// SPDX-License-Identifier: MIT
// Which session is this? The title Claude Code gives a session is also the terminal tab's name and the row in every
// list, so the project's name goes in front of it. No model is asked: the words are Claude Code's own.

/** What Claude Code's file on a session says of its title. */
export type Own = { name?: unknown; nameSource?: unknown }

export const text = (v: unknown) => (typeof v === 'string' ? v.replace(/[\x00-\x1f\x7f-\x9f]/g, ' ').trim() : '')
const bare = (s: string) => s.toLowerCase().replace(/[^a-z0-9]/g, '')

/** "project: title", only for a title Claude Code wrote itself and which does not start with the project already. */
export const titleFor = (project: string | undefined, own: Own | undefined) => {
  const name = text(own?.name)
  if (!project || !name || own?.nameSource !== 'auto') return
  const start = bare(project)
  if (start && bare(name).startsWith(start)) return
  return `${text(project)}: ${name}`
}

/** The session's title, unless it is only the stand-in made from the folder. */
export const titleOf = (own: Own | undefined) => (own?.nameSource === 'derived' ? '' : text(own?.name))

// A line for each tab: the name on the tab, then the title its program set. They differ when a person named the tab.
export const TABS = ['/usr/bin/osascript', '-e', `if application "Ghostty" is not running then return ""
tell application "Ghostty"
set found to ""
repeat with w in windows
repeat with t in tabs of w
set found to found & (name of t) & (character id 31) & (name of focused terminal of t) & linefeed
end repeat
end repeat
return found
end tell`]

/** The name a person gave the tab whose program set this title. Claude Code puts a status mark before the title. */
export const tabOf = (listed: string, title: string) => {
  if (!title) return
  for (const line of listed.split('\n')) {
    const [tab = '', program = ''] = line.split('\x1f')
    const set = text(program)
    // With or without the one mark and its space.
    const isThis = set === title || (set.indexOf(' ') <= 2 && set.slice(set.indexOf(' ') + 1) === title)
    if (isThis && tab !== program && text(tab)) return text(tab)
  }
}
