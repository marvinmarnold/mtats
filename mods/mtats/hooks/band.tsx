// SPDX-License-Identifier: MIT
// The mtats band above the prompt. It reads Claude Code's own list of helpers and the list the mtats
// helper writes; it starts no process and makes no request.
import { atom, read, update } from 'claude-code'
import type { AgentInfo, Register } from 'claude-code'

import type { Helper, Session, Snap } from '../types'

const EMPTY: Snap = { tick: 0, isUp: false, now: 0, id: '', top: '', helpers: [], tasks: 0, sessions: null }
const snap = atom({ plugin: 'mtats', key: 'snap' } as const, EMPTY)
const isOpen = atom({ plugin: 'mtats', key: 'isOpen' } as const, false)

const MODES: Record<string, string> = {
  default: 'ask permissions', plan: 'plan mode', acceptEdits: 'accept edits',
  bypassPermissions: 'bypass permissions', auto: 'auto mode', dontAsk: "don't ask",
}
const WORDS = ['needs you', 'working', 'running', 'idle']
const TOOLS: Record<string, string> = { codex: 'Codex', antigravity: 'Antigravity' }
const MAX_HELPERS = 5

// What the status line said and whether the band was drawn: render hooks may not write state.
let status = ''
let tasks = 0
let drawn = { tick: -1, isUp: false }

const plain = (s: string) => s.replace(/\x1b\]8;[^\x1b]*\x1b\\|\x1b\[[0-9;]*m/g, '')
const firstLine = (s: string) => plain(s).split('\n')[0] ?? ''
const isOurs = (line: string) =>
  /(^| \| )(context \d+%|5h \d+%|(Claude )?week \d+%)|^All sessions: \d|^This session.*helpers? running/.test(line)

const modelName = (id?: string) => {
  const found = /(opus|sonnet|haiku|fable)-(\d+)(?:-(\d{1,2}))?(?!\d)/.exec(id ?? '')
  if (!found) return id ?? '-'
  const [, family = '', major, minor] = found
  return family[0]!.toUpperCase() + family.slice(1) + ' ' + major + (minor ? '.' + minor : '')
}

const kindName = (type: string, own: Record<string, string>) => {
  if (own[type]) return own[type]!
  if (type === 'general-purpose' || type === 'claude') return 'general'
  return type.slice(type.lastIndexOf(':') + 1)
}

const age = (ms: number) => {
  const m = Math.floor(ms / 60000)
  if (m < 60) return Math.max(m, 0) + 'm'
  return m < 1440 ? Math.floor(m / 60) + 'h' : Math.floor(m / 1440) + 'd'
}
const count = (n: number) => (n >= 1000 ? Math.round(n / 1000) + 'k' : n > 0 ? String(n) : '-')

const cut = (s: string, n: number) => {
  if (s.length <= n) return s
  const head = Math.ceil((n - 1) / 2)
  return s.slice(0, head) + '…' + s.slice(s.length - (n - 1 - head))
}

// Whole columns go, the one with the highest `drop` first; only then is a name cut.
type Column = { drop?: number; cells: string[] }
const table = (columns: Column[], width: number) => {
  let kept = columns.filter(c => c.cells.some(Boolean))
  const wide = (c: Column) => Math.max(...c.cells.map(x => x.length))
  const total = () => kept.reduce((n, c) => n + wide(c) + 2, -2)
  for (const drop of [3, 2, 1]) if (total() > width) kept = kept.filter(c => c.drop !== drop)
  const sizes = kept.map(wide)
  sizes[0] = Math.max(8, Math.min(sizes[0]!, width - (total() - sizes[0]!)))
  return (kept[0]?.cells ?? []).map((_, row) =>
    kept.map((c, i) => cut(c.cells[row]!, sizes[i]!).padEnd(sizes[i]!)).join('  ').trimEnd())
}

// Reset times go first, then 5h, then effort; never mode, context or week.
export const topLine = (line: string, mode: string, width: number) => {
  let parts = isOurs(line) ? line.split(' | ').map(p => p.replace('Claude week', 'week')) : []
  parts = parts.filter(p => !/^(All sessions|This session)/.test(p))
  const label = MODES[mode] ?? mode
  const at = parts[0] && !/^(context|5h|week) /.test(parts[0]) ? 1 : 0
  parts.splice(at, 0, label)
  const fits = () => parts.join(' · ').length <= width
  if (!fits()) parts = parts.map(p => p.replace(/ (resets )?\d+[dhm]\w*$/, ''))
  if (!fits()) parts = parts.filter(p => !p.startsWith('5h '))
  if (!fits() && at === 1) parts[0] = parts[0]!.replace(/ (low|medium|high|xhigh|max)$/, '')
  const [before = '', after = ''] = parts.join(' · ').split(label)
  return { before, label, after }
}

const order = (s: Session) => (s.live ? s.state : 9)

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const tick = async () => {
      const last = await read($, snap)
      const home = (await $.env.get('HOME')) ?? ''
      let file: any = null
      let config: any = null
      try {
        file = JSON.parse(await $.fs.read(`${home}/Library/Application Support/mtats/agents/agents.cache`))
      } catch {}
      try {
        config = JSON.parse(await $.fs.read(`${home}/.config/mtats/agent.json`))
      } catch {}
      const helpers: Helper[] = (await $.agent.list())
        .filter((a: AgentInfo) => ['pending', 'running', 'waiting'].includes(a.status))
        .map((a: AgentInfo) => ({
          id: a.id,
          name: (a.description || a.name || a.type).replace(/\s+/g, ' '),
          kind: kindName(a.type, config?.kinds ?? {}),
          model: modelName(a.model),
          startTime: a.startTime,
          tokens: a.tokenCount,
        }))
      const value: Snap = {
        tick: last.tick + 1,
        isUp: drawn.tick === last.tick && drawn.isUp,
        now: await $.clock.now(),
        id: await $.session.id(),
        top: firstLine(status),
        helpers,
        tasks: Math.max(0, tasks - helpers.length),
        sessions: Array.isArray(file?.agents) ? file.agents : null,
      }
      await update($, snap, () => value)
    }
    drawn = { tick: -1, isUp: false }
    await tick()
    // The second tick comes early, so that the doubled lines do not stand for five seconds.
    $.clock.after(1000, tick)
    $.clock.every(5000, tick)
    return next(e)
  })

  on('ui.render', { component: 'StatusLine' }, async ($, e, next) => {
    status = e.props.text ?? ''
    const { isUp } = await read($, snap)
    if (!isUp || e.props.isManaged || !isOurs(firstLine(status))) return next(e)
    const { Box } = $.ui.resolve(e)
    return <Box />
  })

  on('ui.render', { component: 'PromptHint' }, async ($, e, next) => {
    const parts = e.props.hint.split(' · ')
    tasks = Number(/(\d+) background tasks?/.exec(e.props.hint)?.[1] ?? 0)
    const { isUp } = await read($, snap)
    if (!isUp) return next(e)
    const kept = parts.filter(p => !/^(\d+ background tasks?|← (\d+ agents?|for agents))$/.test(p))
    if (kept.length === parts.length) return next(e)
    return next({ ...e, props: { ...e.props, hint: kept.join(' · ') } })
  })

  on('ui.render', { component: 'AgentRow' }, async ($, e, next) => {
    const { isUp, helpers } = await read($, snap)
    const isListed = helpers.slice(0, MAX_HELPERS).some(a => a.id === e.props.id)
    if (!isUp || !isListed) return next(e)
    return next({ ...e, props: { ...e.props, isHidden: true } })
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const s = await read($, snap)
    const open = await read($, isOpen)
    if (e.props.hasSurvey || s.tick === 0) {
      drawn = { tick: s.tick, isUp: false }
      return next(e)
    }
    const { value: mode = 'default' } = await $.state.get({ plugin: 'engine', key: 'mode' } as const)
    const { Box, Button, Text } = $.ui.resolve(e)
    const width = e.props.bodyColumns
    const line = status ? firstLine(status) : s.top
    const top = topLine(line, mode, width - 1)

    const others = (s.sessions ?? []).filter(a => a.id !== s.id).sort((a, b) => order(a) - order(b))
    const live = others.filter(a => a.live)
    const waiting = live.filter(a => a.state === 0)
    const since = (a: Session) => (a.started ? age(s.now - a.started * 1000) : '-')

    const shown = s.helpers.slice(0, MAX_HELPERS)
    const helperRows = table([
      { cells: shown.map(a => a.name) },
      { drop: 1, cells: shown.map(a => a.kind) },
      { drop: 2, cells: shown.map(a => a.model) },
      { cells: shown.map(a => age(s.now - a.startTime)) },
      { drop: 3, cells: shown.map(a => count(a.tokens)) },
    ], width - 3)
    const otherRows = table([
      { cells: others.map(a => a.name) },
      { cells: others.map(a => (!a.live ? 'stopped' : a.state === 0 ? 'needs you' : (WORDS[a.state] ?? '-'))) },
      { drop: 1, cells: others.map(a => (a.tool === 'claude' ? '' : (TOOLS[a.tool] ?? a.tool))) },
      { drop: 2, cells: others.map(() => '-') },
      { cells: others.map(since) },
      { drop: 3, cells: others.map(() => '-') },
    ], width - 3)

    const name = s.sessions?.find(a => a.id === s.id)?.name
    const helperCount = s.helpers.length
    const session = ['This session', name && cut(name, 40),
      helperCount > 0 && `${helperCount} helper${helperCount === 1 ? '' : 's'}`,
      s.tasks > 0 && `${s.tasks} task${s.tasks === 1 ? '' : 's'}`].filter(Boolean).join(' · ')
    const first = waiting[0]
    let summary = `Other sessions · ${live.length}`
    if (first) {
      summary += ` · ${waiting.length} need${waiting.length === 1 ? 's' : ''} you`
      if (!open) summary += `: ${cut(first.name, Math.max(8, width - summary.length - 16))}, ${since(first)}`
    }

    drawn = { tick: s.tick, isUp: !e.props.isCollapsed }
    return (
      <Box flexDirection="column">
        <Text wrap="truncate">
          {top.before}
          <Text color={mode === 'bypassPermissions' ? 'warning' : undefined}>{top.label}</Text>
          {top.after}
        </Text>
        <Text bold wrap="truncate">{session}</Text>
        {shown.map((helper, i) => (
          <Box paddingLeft={2} key={helper.id}>
            <Button key={'helper-' + helper.id} plain label={helperRows[i]!} onPress={async () => { await $.ui.view({ agentId: helper.id }) }} />
          </Box>
        ))}
        {s.helpers.length > MAX_HELPERS && <Text dimColor>{`  and ${s.helpers.length - MAX_HELPERS} more`}</Text>}
        {others.length > 0 && (
          <Box gap={2}>
            <Text wrap="truncate" color={first ? 'warning' : undefined}>{summary}</Text>
            <Button key="others" hotkey="o" label={open ? 'Hide' : 'Show'} onPress={() => update($, isOpen, v => !v)} />
          </Box>
        )}
        {open && others.map((a, i) => (
          <Text key={a.id} wrap="truncate" color={a.live && a.state === 0 ? 'warning' : undefined} dimColor={!a.live}>
            {(a.live && a.state === 0 ? '! ' : '  ') + otherRows[i]}
          </Text>
        ))}
      </Box>
    )
  })
}
