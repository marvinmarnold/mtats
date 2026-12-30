// SPDX-License-Identifier: MIT
// The mtats lines under the prompt: the general line in the status line's place, the sessions in the hint
// line's. It reads Claude Code's own list of helpers and the list the mtats
// helper writes; it starts no process and makes no request.
import { atom, read, update } from 'claude-code'
import type { AgentInfo, Register } from 'claude-code'

import type { Helper, Session, Snap } from '../types'

const EMPTY: Snap = { now: 0, id: '', top: '', helpers: [], tasks: 0, sessions: null }
const snap = atom({ plugin: 'mtats', key: 'snap' } as const, EMPTY)
const isOpen = atom({ plugin: 'mtats', key: 'isOpen' } as const, false)

const MODES: Record<string, string> = {
  default: 'manual mode', plan: 'plan mode', acceptEdits: 'accept edits',
  bypassPermissions: 'bypass permissions', auto: 'auto mode', dontAsk: "don't ask",
}
// What Claude Code draws at the left of the hint line in each mode, outside the part a mod may draw. Our lines
// start that far to the left and cover it, as the general line already names the mode.
const LABELS: Record<string, string> = {
  default: '⏸ manual mode on · ', plan: '⏸ plan mode on · ', acceptEdits: '⏵⏵ accept edits on · ',
  bypassPermissions: '⏵⏵ bypass permissions on · ', auto: '⏵⏵ auto mode on · ', dontAsk: "⏵⏵ don't ask on · ",
}
const WORDS = ['needs you', 'working', 'running', 'idle']
const TOOLS: Record<string, string> = { codex: 'Codex', antigravity: 'Antigravity' }
const MAX_HELPERS = 5

// What the status line and the hint line said: render hooks may not write state.
let status = ''
let tasks = 0

// One meaning a colour, as in the app: red is bypass or a limit almost gone, orange a limit on its way, yellow
// somebody waiting for you, green at work. Only yellow and a red limit are bold. The theme has no orange.
const ORANGE = '#d9730d'
type Part = { text: string; color?: string; bold?: boolean; dim?: boolean }
const level = (percent: number): Omit<Part, 'text'> =>
  percent >= 90 ? { color: 'error', bold: true } : percent >= 75 ? { color: ORANGE } : {}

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
    kept.map((c, i) => cut(c.cells[row]!, sizes[i]!).padEnd(sizes[i]!) + '  '))
}

// Reset times go first, then 5h, then effort; never mode, context or week.
export const topLine = (line: string, mode: string, width: number): Part[] => {
  let parts = isOurs(line) ? line.split(' | ').map(p => p.replace('Claude week', 'week')) : []
  parts = parts.filter(p => !/^(All sessions|This session)/.test(p))
  const label = MODES[mode] ?? mode
  const at = parts[0] && !/^(context|5h|week) /.test(parts[0]) ? 1 : 0
  parts.splice(at, 0, label)
  const fits = () => parts.join(' · ').length <= width
  if (!fits()) parts = parts.map(p => p.replace(/ (resets )?\d+[dhm]\w*$/, ''))
  if (!fits()) parts = parts.filter(p => !p.startsWith('5h '))
  if (!fits() && at === 1) parts[0] = parts[0]!.replace(/ (low|medium|high|xhigh|max)$/, '')
  return parts.flatMap((p, i): Part[] => {
    const lead: Part[] = i ? [{ text: ' · ', dim: true }] : []
    if (i === at) return [...lead, { text: p, color: mode === 'bypassPermissions' ? 'error' : undefined }]
    const [, used, percent, rest = ''] = /^(.*?(\d+)%)(.*)$/.exec(p) ?? []
    if (!used) return [...lead, { text: p }]
    return [...lead, { text: used, ...level(Number(percent)) }, { text: rest, dim: true }]
  })
}

const order = (s: Session) => (s.live ? s.state : 9)

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const tick = async () => {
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
        now: await $.clock.now(),
        id: await $.session.id(),
        top: firstLine(status),
        helpers,
        tasks: Math.max(0, tasks - helpers.length),
        sessions: Array.isArray(file?.agents) ? file.agents : null,
      }
      await update($, snap, () => value)
    }
    await tick()
    $.clock.every(5000, tick)
    try {
      await $.command.register({ name: 'mtats', description: 'Show or hide your other sessions under the prompt', immediate: true })
    } catch {} // the name is taken: Show and Hide still take a click
    return next(e)
  })

  // The keyboard's way to what a click on Show or Hide does.
  on('command.run', { command: 'mtats' }, async $ => {
    await update($, isOpen, v => !v)
    return { text: (await read($, isOpen)) ? 'Other sessions are shown.' : 'Other sessions are hidden.' }
  })

  on('ui.render', { component: 'StatusLine' }, async ($, e, next) => {
    status = e.props.text ?? ''
    const s = await read($, snap)
    const { value: mode = 'default' } = await $.state.get({ plugin: 'engine', key: 'mode' } as const)
    const { Box, Text } = $.ui.resolve(e)
    const line = status ? firstLine(status) : s.top
    const top = topLine(line, mode, e.props.columns - 1)
    const general = (
      <Text wrap="truncate">
        {top.map((p, i) => <Text key={String(i)} color={p.color} bold={p.bold} dimColor={p.dim}>{p.text}</Text>)}
      </Text>
    )
    // Somebody else's status line stays, with the mode under it.
    if (e.props.isManaged || (line && !isOurs(line))) return <Box flexDirection="column">{await next(e)}{general}</Box>
    return general
  })

  on('ui.render', { component: 'AgentRow' }, async ($, e, next) => {
    const { helpers } = await read($, snap)
    if (!helpers.slice(0, MAX_HELPERS).some(a => a.id === e.props.id)) return next(e)
    return next({ ...e, props: { ...e.props, isHidden: true } })
  })

  on('ui.render', { component: 'PromptHint' }, async ($, e, next) => {
    tasks = [...e.props.hint.matchAll(/(\d+) (?:background tasks?|shells?|monitors?)\b/g)].reduce((n, m) => n + Number(m[1]), 0)
    if (e.surface !== 'terminal') return next(e)
    const s = await read($, snap)
    const open = await read($, isOpen)
    const { Box, Button, Text } = $.ui.resolve(e)
    const width = (e.viewport?.columns ?? 80) - 4
    const { value: mode = 'default' } = await $.state.get({ plugin: 'engine', key: 'mode' } as const)
    const covered = (LABELS[mode] ?? '').length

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
    const summary = `Other sessions · ${live.length}`
    let need = first ? `${waiting.length} need${waiting.length === 1 ? 's' : ''} you` : ''
    if (first && !open) need += `: ${cut(first.name, Math.max(8, width - summary.length - need.length - 20))}, ${since(first)}`
    const wordStyle = (a: Session): Omit<Part, 'text'> =>
      !a.live || a.state > 1 ? { dim: true } : a.state === 0 ? { color: 'warning', bold: true } : { color: 'success' }

    return (
      <Box flexDirection="column" marginLeft={-covered}>
        <Text wrap="truncate">{session.padEnd(covered)}</Text>
        {shown.map((helper, i) => (
          <Box paddingLeft={2} key={helper.id}>
            <Button key={'helper-' + helper.id} plain label={helper.name} onPress={async () => { await $.ui.view({ agentId: helper.id }) }}>
              <Text wrap="truncate">{helperRows[i]![0]}<Text dimColor>{helperRows[i]!.slice(1).join('')}</Text></Text>
            </Button>
          </Box>
        ))}
        {s.helpers.length > MAX_HELPERS && <Text dimColor>{`  and ${s.helpers.length - MAX_HELPERS} more`}</Text>}
        {others.length > 0 && (
          <Box gap={2}>
            <Text wrap="truncate">{summary}{need ? ' · ' : ''}<Text color="warning" bold>{need}</Text></Text>
            <Button key="others" label={open ? 'Hide' : 'Show'} onPress={() => update($, isOpen, v => !v)} />
          </Box>
        )}
        {open && others.map((a, i) => {
          const [name, word, ...rest] = otherRows[i]!
          const style = wordStyle(a)
          return (
            <Text key={a.id} wrap="truncate">
              {'  '}<Text dimColor={!a.live}>{name}</Text>
              <Text color={style.color} bold={style.bold} dimColor={style.dim}>{word}</Text>
              <Text dimColor>{rest.join('')}</Text>
            </Text>
          )
        })}
      </Box>
    )
  })
}
