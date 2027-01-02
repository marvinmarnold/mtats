import { expect, mock, test } from 'claude-code/testing'

import SCENE from './fixtures/agents.cache'
import BOARDS from './fixtures/score'
import { canClose, noteFor, topLine } from './hooks/band'
import { command, folderOf, nextText, parseGoal, threadsOf, threadText } from './hooks/goal'
import { tabOf, titleFor } from './hooks/name'
import { boardOf, cardOf, daysBefore, pointsOf, scoreOf, short, tally, columns, cut } from './hooks/score'
import { beatOf, commandOf, isMoving, percentOf, processesOf, steady, toward } from './hooks/live'
import { isNewer, newerThanRunning, VERSION } from './hooks/version'

const hint = (columns: number, text = '2 shells · (shift+tab to cycle) · ← 5 agents') => ({
  plugin: 'mtats', component: 'PromptHint' as const, surface: 'terminal' as const,
  viewport: { columns, rows: 40, isFullscreen: true },
  props: { isDraft: false, isWorking: false, hint: text },
})
const line = (text: string | null, columns = 120) => ({
  plugin: 'mtats', component: 'StatusLine' as const, surface: 'terminal' as const,
  props: { text, isManaged: false, isWorking: false, maxRows: 5, columns },
})

const STATUS = 'Opus 5.6 high | context 33% | 5h 20% resets 2h10m | Claude week 82% resets 3d4h\n\u001b[1mAll sessions: 2\u001b[0m'
const NOW = 1_000_000_000
const CACHE = JSON.stringify({ agents: [
  { id: 'me', name: 'This work', tool: 'claude', state: 1, live: true, started: NOW / 1000 - 60 },
  { id: 'b', name: 'Claude Code startup', tool: 'claude', state: 0, live: true, started: NOW / 1000 - 360 },
  { id: 'c', name: 'shop-api', tool: 'codex', state: 2, live: true, started: NOW / 1000 - 540 },
  { id: 'd', name: 'old job', tool: 'claude', state: 3, live: false },
] })

// The day files, by date; a test writes to one as a turn would.
type Days = Record<string, string>
// What the helper keeps for this session.
let own = ''
// What else lies in the agents folder, as a listing gives it.
let others: { name: string; kind: 'file' | 'dir' | 'other'; isLink: boolean }[] = []
// The live files of sessions, by id; a session on the old mod has none.
let lives: Record<string, string> = {}
// Every file and folder asked for.
let reads: string[] = []
// The mod's own manifest as it stands on disk.
let manifest = ''
// Claude Code's own file on each session, by pid.
let files: Record<string, string> = {}

// Each agent row as Claude Code would draw it.
let rows: Record<string, any> = {}

// Claude Code's file on a session, which has no time of a prompt while it is new.
const fileOf = (id: string, promptedAt?: number, version = '2.1.358') =>
  JSON.stringify({ sessionId: id, version, status: 'idle', statusUpdatedAt: NOW - 1_800_000, promptedAt })

const markOf = (text: string) => [...text].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 1e9, 0)

let panes: string[] = []
let copies: string[] = []
// What the clipboard and the pane answer.
let clipboard: 'takes' | 'refuses' | 'throws' = 'takes'
let isOld = false
let isUnplaced = false

// The environment of a Linux machine, or undefined on a Mac.
let linux: Record<string, string> | undefined
function engine(on: any, helpers: number, cache: string | null, list?: object[], notes?: object, days: Days = {}, at = NOW) {
  const clock = mock.clock(on, { now: at })
  own = ''
  manifest = ''
  others = []
  lives = {}
  reads = []
  rows = {}
  const isLinux = !!linux
  const dayOf = (path: string) => days[/usage-(.*)\.jsonl$/.exec(path)?.[1] ?? '']
  on('fs.stat', (_: any, e: any) => {
    const name = e.path.slice(e.path.lastIndexOf('/') + 1)
    const day = /^usage-(.*)\.jsonl$/.exec(name)?.[1]
    const text = day ? days[day] : name === 'agents.cache' ? cache ?? undefined
      : name === 'notes.json' ? notes && JSON.stringify(notes) : name === 'claude-me.json' ? own || undefined
      : undefined
    reads.push(e.path)
    if (text === undefined) return { deny: 'ENOENT' }
    return { value: { kind: 'file', size: text.length, mtimeMs: markOf(text), isLink: false } }
  })
  // A folder's files, each with a mark that changes with its words.
  const entries = (all: Record<string, string>) => ({ value: Object.entries(all).map(([name, text]) =>
    ({ name, kind: 'file' as const, size: text.length, mtimeMs: markOf(text), isLink: false })) })
  on('fs.list', (_: any, e: any) => {
    reads.push(e.path)
    if (e.path.endsWith('/agents/live')) return entries(lives)
    if (e.path.endsWith('/.claude/sessions')) return entries(Object.fromEntries(Object.entries(files).map(([pid, text]) => [`${pid}.json`, text])))
    const listed = entries({
      ...(cache ? { 'agents.cache': cache } : {}), ...(notes ? { 'notes.json': JSON.stringify(notes) } : {}),
      ...(own ? { 'claude-me.json': own } : {}), ...Object.fromEntries(Object.entries(days).map(([day, text]) => [`usage-${day}.jsonl`, text])),
    })
    return { value: [...listed.value, ...others.map(o => ({ ...o, size: 0, mtimeMs: 0 }))] }
  })
  mock.env(on, { HOME: '/h', ...(linux ?? {}) })
  panes = []
  copies = []
  clipboard = 'takes'
  isOld = false
  isUnplaced = false
  on('ui.open', (_: any, e: any) => {
    if (isOld) return { deny: 'unknown call' }
    panes = [e.id]
    return { value: isUnplaced ? { isPlaced: false, reason: 'no surface' } : { isPlaced: true } }
  })
  on('ui.close', () => {
    panes = []
    return { value: undefined }
  })
  on('ui.panes', () => ({ value: panes.map(id => ({ id, title: id })) }))
  on('ui.copy', (_: any, e: any) => {
    copies.push(e.text)
    if (clipboard === 'throws') return { deny: 'no clipboard' }
    return { value: clipboard === 'takes' ? { isCopied: true } : { isCopied: false, reason: 'no' } }
  })
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('command.register', () => ({ value: { command: 'mtats' } }))
  on('session.id', () => ({ value: 'me' }))
  on('session.cwd', () => ({ value: '/h/code/website' }))
  on('state.get', (_: any, e: any, next: any) => (e.key === 'mode' ? { value: { value: 'bypassPermissions', version: 1 } } : next(e)))
  on('fs.read', (_: any, e: any) => {
    reads.push(e.path)
    if (isLinux && e.path === '/proc/sys/kernel/ostype') return { value: 'Linux\n' }
    if (e.path.endsWith('/.claude-plugin/plugin.json')) return manifest ? { value: manifest } : { deny: 'ENOENT' }
    const pid = /\.claude\/sessions\/(\d+)\.json$/.exec(e.path)?.[1]
    if (pid) return { value: files[pid] ?? '' }
    const live = /agents\/live\/([\w-]+)$/.exec(e.path)?.[1]
    if (live) return lives[live] === undefined ? { deny: 'ENOENT' } : { value: lives[live] }
    if (cache && e.path.endsWith('agents.cache')) return { value: cache }
    if (own && e.path.endsWith('claude-me.json')) return { value: own }
    if (dayOf(e.path) !== undefined) return { value: dayOf(e.path) }
    if (notes && e.path.endsWith('notes.json')) return { value: JSON.stringify(notes) }
    return { value: '' }
  })
  on('session.state', (_: any, e: any) => ({ status: e.status }))
  on('agent.list', () => ({
    value: list ?? Array.from({ length: helpers }, (_, i) => ({
      id: 'h' + i, description: 'Helper number ' + i, type: 'general-purpose', status: 'running',
      model: 'claude-haiku-5-5', startTime: NOW - 120_000, tokenCount: 61_000,
    })),
  }))
  on('ui.render', { component: 'StatusLine' }, ($: any, e: any) => {
    const { Text } = $.ui.resolve(e)
    return <Text>{String(e.props.text).replace(/\x1b\[[0-9;]*m/g, '')}</Text>
  })
  on('ui.render', { component: 'AgentRow' }, ($: any, e: any) => {
    rows[e.props.id] = e.props
    const { Text } = $.ui.resolve(e)
    return <Text>{e.props.id}</Text>
  })
  on('ui.render', { component: 'PromptHint' }, ($: any, e: any) => {
    const { Text } = $.ui.resolve(e)
    return <Text>{e.props.hint}</Text>
  })
  return clock
}

const start = ($: any) => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
const words = async (ui: any) => JSON.stringify(await ui.drawn())
// What stands on screen, without the colours.
const textOf = (node: any): string =>
  typeof node === 'string' || typeof node === 'number' ? String(node)
    : Array.isArray(node) ? node.map(textOf).join('')
      : node ? textOf(node.children ?? node.props?.children ?? '') + (node.props?.label ?? '') : ''

for (const width of [45, 60, 76, 100, 200]) {
  test(`draws at ${width} columns`, async ($, on) => {
    engine(on, 3, CACHE)
    await start($)
    const ui = await $.ui.mount(hint(width))
    const seen = await words(ui)
    expect(seen.includes('shift+tab')).toBe(false)
    expect(textOf(await ui.drawn())).toContain(`${width < 64 ? '' : 'This session · '}${width < 100 ? '~/code…bsite' : '~/code/website'} · ● Keep open: 3 helpers at work`)
    expect(textOf(await ui.drawn())).toContain('● 1 needs you')
    expect(seen).toContain('Helper number 0')
    await ui.press({ key: 'others' })
    await ui.press({ key: 'quiet' })
    const open = await words(ui)
    // Closed, the count of quiet ones may give way to a name; open, it has its own line.
    expect(textOf(await ui.drawn())).toContain('1 quiet')
    expect(open).toContain('and 1 stopped')
    // A narrow terminal goes without the model and the verdict, and the lines keep to their own width.
    expect(open.includes('Codex')).toBe(width >= 100)
    expect((await ui.drawn() as any).props.width).toBe(width - 4)
    // This session's own verdict, and in the list that of the one that waits.
    expect(open.split('Keep open').length - 1).toBe(width >= 64 ? 2 : 1)
    await ui.unmount()
  })
}

test('no helpers, then eight', async ($, on) => {
  engine(on, 8, CACHE)
  await start($)
  const ui = await $.ui.mount(hint(100))
  expect(await words(ui)).toContain('and 3 more')
  await ui.unmount()
})

test('no helpers and no cache', async ($, on) => {
  engine(on, 0, null)
  await start($)
  const ui = await $.ui.mount(hint(100))
  const seen = await words(ui)
  expect(seen).toContain('This session')
  expect(seen.includes('Other sessions')).toBe(false)
  await ui.unmount()
})

// Twelve sessions with long names and large numbers, two of them nothing was asked in yet.
const LONG = 'Rework the made-up orchard inventory and its sharing page for autumn'
const CROWD = JSON.stringify({ agents: Array.from({ length: 12 }, (_, i) => ({
  id: 'x' + i, name: `${i} ${LONG}`, tool: 'claude', state: i === 0 ? 0 : i < 9 ? 1 : 2, live: true, pid: 100 + i,
  says: i === 0 ? 'needs you: input needed' : i < 9 ? 'working' : 'replied', started: NOW / 1000 - 90_000,
})) })
const crowd = (on: any) => {
  const clock = engine(on, 0, CROWD)
  lives = Object.fromEntries(Array.from({ length: 9 }, (_, i) => ['x' + i, JSON.stringify({ out: 10_612_345, moved: NOW })]))
  files = { 110: fileOf('x10'), 111: fileOf('x11') }
  return clock
}
// Every list row as drawn: its indent and its words.
const rowsOf = (node: any, found: number[] = []): number[] => {
  if (Array.isArray(node)) node.forEach(n => rowsOf(n, found))
  else if (node && typeof node === 'object') {
    const kids = node.children ?? node.props?.children
    if (node.props?.paddingLeft === 2) found.push(2 + columns(textOf(kids?.[0]?.children ?? kids?.[0]?.props?.children ?? kids)))
    rowsOf(kids, found)
  }
  return found
}

for (const columns of [80, 100, 101, 104, 110, 120, 150]) {
  test(`a list row takes one line at ${columns} columns, and what does not fit is behind More`, async ($, on) => {
    const clock = crowd(on)
    await start($)
    const ui = await $.ui.mount({ ...hint(columns), viewport: { columns, rows: 30, isFullscreen: true } })
    await ui.press({ key: 'others' })
    await clock.advance(6000)
    const tree = await ui.drawn()
    const widths = rowsOf(tree)
    expect(widths.length).toBeGreaterThan(0)
    for (const w of widths) expect(w).toBeLessThanOrEqual(columns - 4)
    // 30 rows of screen leave 7 lines under the two headers, rows and the More line together.
    expect(widths.length).toBeLessThanOrEqual(6)
    expect(textOf(tree)).toContain('More')
    // The ones that can go are on the first page.
    expect(textOf(tree)).toContain('Safe to close ')
    await ui.unmount()
  })
}

test('emoji and East Asian characters count two columns, in a cut and in a row', async ($, on) => {
  expect([columns('abc'), columns('果樹園'), columns('🍎✔️'), columns('e\u0301')]).toEqual([3, 6, 4, 1])
  expect(cut('果樹園の在庫と共有ページ', 9)).toBe('果樹…ージ')
  const list = JSON.parse(CACHE).agents.map((a: any) => ({ ...a, name: '果樹園の在庫と共有ページ 🍎🍐🍊 '.repeat(3) }))
  engine(on, 0, JSON.stringify({ agents: list }))
  await start($)
  const ui = await $.ui.mount(hint(100))
  await ui.press({ key: 'others' })
  const widths = rowsOf(await ui.drawn())
  expect(widths.length).toBeGreaterThan(0)
  for (const w of widths) expect(w).toBeLessThanOrEqual(96)
  await ui.unmount()
})

test('the live file says whether this session can be closed, and since when, with no reason', async ($, on) => {
  const clock = engine(on, 1, null)
  const written: any[] = []
  on('process.run', (_: any, e: any) => {
    if (e.argv[0] === '/bin/sh') written.push(JSON.parse(e.init.stdin))
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  await start($)
  await clock.advance(2000)
  expect(written.at(-1).close).toEqual({ verdict: 'Keep open', at: NOW })
  expect(Object.keys(written.at(-1)).sort()).toEqual(['at', 'close', 'id', 'moved', 'out'])
})

test('a quiet session writes its live file again once a minute, and no more often', async ($, on) => {
  const clock = engine(on, 0, null)
  const written: any[] = []
  on('process.run', (_: any, e: any) => {
    if (e.argv[0] === '/bin/sh') written.push(JSON.parse(e.init.stdin))
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  await start($)
  await clock.advance(2000)
  expect(written.length).toBe(1)
  await clock.advance(55_000)
  expect(written.length).toBe(1)
  await clock.advance(10_000)
  expect(written.length).toBe(2)
  expect(written[1].at - written[0].at).toBeGreaterThanOrEqual(60_000)
  expect(written[1].close).toEqual(written[0].close)
  await clock.advance(120_000)
  expect(written.length).toBeLessThanOrEqual(4)
})

test('the closed line drops words before it cuts the name', async ($, on) => {
  const name = 'Orchard inventory sharing'
  const list = JSON.parse(CACHE).agents
  list[1] = { ...list[1], name }
  engine(on, 0, JSON.stringify({ agents: list.slice(0, 3) }))
  const ran: unknown[] = []
  on('process.run', (_: any, e: any) => {
    ran.push(e.argv)
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  await start($)
  const ui = await $.ui.mount(hint(76))
  expect(textOf(await ui.drawn())).toContain('● 1 needs you')
  expect(textOf(await ui.drawn())).toContain(`· ${name}, `)
  // The button goes to the one that needs you first, shut or open.
  await ui.press({ key: 'needy' })
  expect(JSON.stringify(ran)).toBe(JSON.stringify([['/usr/bin/open', list[1].link ?? 'mtats://agent/' + list[1].id]]))
  await ui.unmount()
})

test('the general line: mode in red, the week by its pace', async ($, on) => {
  engine(on, 0, CACHE)
  await start($)
  for (const [week, left, look] of [[50, '3d12h', null], [45, '3d12h', null], [55, '3d12h', null], [44, '3d12h', '#2f9bff'],
    [56, '3d12h', 'warning'], [69, '3d12h', 'warning'], [70, '3d12h', '#ff3b30'], [100, '20m', 'warning']] as const) {
    const ui = await $.ui.mount(line(STATUS.replace('week 82% resets 3d4h', `week ${week}% resets ${left}`)))
    const seen = await words(ui)
    expect(seen).toContain('bypass permissions')
    expect(textOf(await ui.drawn())).toContain(`week ${week}% / `)
    expect(seen.split('"error"').length - 1).toBe(1)
    for (const color of ['#2f9bff', 'warning', '#ff3b30']) expect(seen.includes(`"${color}"`)).toBe(color === look)
    await ui.unmount()
  }
})

test('far ahead glows, and the clock for it stops with the red', async ($, on) => {
  const clock = engine(on, 0, null)
  const hot = STATUS.replace('82%', '95%')
  await start($)
  const ui = await $.ui.mount(line(hot))
  await clock.advance(5000)
  const seen = new Set<boolean>()
  for (let i = 0; i < 4; i++) {
    await clock.advance(1000)
    seen.add((await words(ui)).includes('#ff3b30'))
  }
  expect(seen.size).toBe(2)
  expect((await words(ui)).includes('"warning"')).toBe(false)
  await ui.unmount()
  const calm = await $.ui.mount(line(STATUS.replace('82%', '55%')))
  await clock.advance(5000)
  const before = await words(calm)
  await clock.advance(1000)
  expect(await words(calm)).toBe(before)
  expect(before.includes('#ff')).toBe(false)
})

test('a new session is safe to close until something is asked in it', async ($, on) => {
  const at = NOW / 1000
  const cache = { agents: [{ id: 'me', name: 'website-c5', tool: 'claude', state: 3, group: 2, live: true, started: at - 60, replied: at - 60 }] }
  const clock = engine(on, 0, JSON.stringify(cache), undefined, { at, sessions: {} })
  files = { 9: fileOf('me') }
  await start($)
  const ui = await $.ui.mount(hint(120, ''))
  expect(textOf(await ui.drawn())).toContain('● Safe to close · website-c5')
  await $.session.state({ status: 'idle' })
  expect(textOf(await ui.drawn())).toContain('● Safe to close')
  await $.session.state({ status: 'busy' })
  expect(textOf(await ui.drawn())).toContain('● Keep open: in a turn')
  await $.session.state({ status: 'idle' })
  expect(textOf(await ui.drawn())).toContain('● Safe to close')
  await $.session.state({ status: 'busy' })
  files = { 9: fileOf('me', NOW) }
  await $.session.state({ status: 'idle' })
  await clock.advance(5000)
  expect(textOf(await ui.drawn())).toContain('● Checking if it can be closed')
  files = { 9: fileOf('me') }
  await $.session.state({ status: 'idle' })
  expect(textOf(await ui.drawn())).toContain('● Safe to close')
  files = {}
})

test('another session is new only where its file can say so and names no prompt', async ($, on) => {
  const at = NOW / 1000
  const one = (id: string, pid: number) =>
    ({ id, name: 'tab ' + id, tool: 'claude', state: 3, group: 2, live: true, pid, cwd: '/h/code/shop.api', started: at - 3600, replied: at - 1800 })
  const clock = engine(on, 0, JSON.stringify({ agents: [one('n', 1), one('p', 2), one('o', 3), one('k', 4)] }))
  // The second was asked something; the third runs in a Claude Code that may not write the time; the fourth
  // was asked something, and an earlier process of it left a file that says nothing of it.
  files = { 1: fileOf('n'), 2: fileOf('p', NOW - 1_900_000), 3: fileOf('o', undefined, '2.1.300'),
    4: fileOf('k', NOW - 1_900_000), 5: fileOf('k') }
  await start($)
  const ui = await $.ui.mount(hint(160))
  // Counted with the list closed too.
  expect(textOf(await ui.drawn())).toContain('1 safe to close')
  await ui.press({ key: 'others' })
  await ui.press({ key: 'quiet' })
  await clock.advance(6000)
  const seen = textOf(await ui.drawn())
  expect(seen).toContain('1 safe to close')
  expect(/Safe to close[^\n]*?tab n/.test(seen)).toBe(true)
  // Nothing was asked in it, so it never replied.
  expect(seen).toMatch(/new +Safe to close [^●]*?tab n/)
  files = {}
})

test('the five hours and the context keep their steps', async ($, on) => {
  engine(on, 0, CACHE)
  await start($)
  for (const [used, look] of [[74, null], [75, '#d9730d'], [89, '#d9730d'], [90, 'error']] as const) {
    const ui = await $.ui.mount(line(STATUS.replace('5h 20%', `5h ${used}%`)))
    const seen = await words(ui)
    expect(seen.split('"error"').length - 1).toBe(look === 'error' ? 2 : 1)
    expect(seen.includes('#d9730d')).toBe(look === '#d9730d')
    await ui.unmount()
  }
})

test('somebody else\'s status line stays', async ($, on) => {
  engine(on, 0, CACHE)
  await start($)
  const seen = await words(await $.ui.mount(line('my own line')))
  expect(seen).toContain('my own line')
  expect(seen).toContain('bypass permissions')
})

test('background shells are counted, and /mtats opens and closes the list', async ($, on) => {
  const clock = engine(on, 0, CACHE)
  await start($)
  const ui = await $.ui.mount(hint(120))
  await clock.advance(5000)
  expect(await words(await $.ui.mount(line(STATUS)))).toContain('2 background tasks')
  expect((await words(ui)).includes('shop-api')).toBe(false)
  await $.command.run({ command: 'mtats', args: '' })
  expect((await words(ui)).includes('shop-api')).toBe(false)
  await ui.press({ key: 'quiet' })
  expect(await words(ui)).toContain('shop-api')
  await $.command.run({ command: 'mtats', args: '' })
  expect((await words(ui)).includes('shop-api')).toBe(false)
})

test('a click on a session opens its signed link, and one on a stopped session does nothing', async ($, on) => {
  engine(on, 0, CACHE.replace('"id":"b"', '"id":"b","link":"mtats://agent/b?k=1","model":"Opus 5.6","tokens":120000'))
  const ran: unknown[] = []
  on('process.run', (_: any, e: any) => {
    ran.push(e.argv)
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  await start($)
  const ui = await $.ui.mount(hint(120))
  await ui.press({ key: 'others' })
  expect(await words(ui)).toContain('Opus 5.6')
  expect((await words(ui)).includes('120k')).toBe(false)
  expect((await words(ui)).includes('old job')).toBe(false)
  await ui.press({ key: 'open-b' })
  expect(JSON.stringify(ran)).toBe('[["/usr/bin/open","mtats://agent/b?k=1"]]')
})

test('a short window lists what fits and counts the rest', async ($, on) => {
  const many = JSON.stringify({ agents: Array.from({ length: 12 }, (_, i) => (
    { id: 's' + i, name: 'Session ' + i, tool: 'claude', state: 1, live: true, started: 1 })) })
  engine(on, 0, many)
  await start($)
  const ui = await $.ui.mount({ ...hint(120), viewport: { columns: 120, rows: 26, isFullscreen: true } })
  await ui.press({ key: 'others' })
  const seen = await words(ui)
  expect(seen).toContain('Session 3')
  expect(seen.includes('Session 4')).toBe(false)
  expect(seen).toContain('1–4 of 12')
  // The button walks through all of them, and then back to the first.
  const found = new Set<string>()
  for (let i = 0; i < 3; i++) {
    for (const [name] of textOf(await ui.drawn()).matchAll(/Session \d+/g)) found.add(name)
    await ui.press({ key: 'more' })
  }
  expect(found.size).toBe(12)
  expect(textOf(await ui.drawn())).toContain('1–4 of 12')
})

test('Show quiet goes to the quiet ones, also when the others fill the list', async ($, on) => {
  const many = JSON.stringify({ agents: Array.from({ length: 10 }, (_, i) => (
    { id: 's' + i, name: (i < 7 ? 'Busy ' : 'Calm ') + i, tool: 'claude', state: i < 7 ? 1 : 3, group: i < 7 ? 1 : 2, live: true, started: 1 })) })
  engine(on, 0, many)
  await start($)
  const ui = await $.ui.mount({ ...hint(120), viewport: { columns: 120, rows: 26, isFullscreen: true } })
  await ui.press({ key: 'others' })
  expect(textOf(await ui.drawn()).includes('Calm')).toBe(false)
  await ui.press({ key: 'quiet' })
  const seen = textOf(await ui.drawn())
  for (const name of ['Calm 7', 'Calm 8', 'Calm 9', '8–10 of 10', 'Back to top']) expect(seen).toContain(name)
  await ui.press({ key: 'quiet' })
  expect(textOf(await ui.drawn())).toContain('Busy 0')
  await ui.unmount()
  // Too short for a row of their own: one session and one row with both buttons.
  const short = await $.ui.mount({ ...hint(120), viewport: { columns: 120, rows: 20, isFullscreen: true } })
  const tight = textOf(await short.drawn())
  expect(tight).toContain('1–1 of 7')
  expect(tight).toContain('MoreShow quiet')
  expect(tight.includes('3 quiet  ')).toBe(false)
  await short.press({ key: 'quiet' })
  expect(textOf(await short.drawn())).toContain('Calm 7')
})

test('each turn that reports its use adds one line, a helper\'s too, under the repository of a worktree', async ($, on) => {
  engine(on, 0, null)
  const runs: any[] = []
  on('process.run', (_: any, e: any) => {
    runs.push(e)
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  on('session.repo', () => ({ value: { root: '/h/code/website', remote: null, isKnown: false } }))
  on('session.root', () => ({ value: '/h/code/website/.claude/worktrees/fix' }))
  on('turn.complete', (_: any, e: any) => ({ text: e.answer }))
  const usage = {
    model: 'claude-sonnet-5-6', input_tokens: 1, output_tokens: 2, cache_creation_input_tokens: 3,
    cache_read_input_tokens: 4, ephemeral_5m_input_tokens: 1, ephemeral_1h_input_tokens: 2,
  }
  const turn = { answer: '', durationMs: 1, isAborted: false, reason: 'answer' as const }
  await $.turn.complete({ ...turn, turnId: 'a', usage })
  await $.turn.complete({ ...turn, turnId: 'b', agentId: 'h0', usage })
  await $.turn.complete({ ...turn, turnId: 'c' })
  await $.turn.complete({ ...turn, turnId: 'd', usage: { ...usage, model: 'glm-5.3' } })
  expect(runs.length).toBe(2)
  const sent = JSON.stringify(runs[1])
  expect(sent).toContain('usage-1970-01-12.jsonl')
  expect(sent).toContain('cat >>')
  const line = JSON.parse(runs[1].init.stdin)
  expect(line).toEqual({ t: NOW / 1000, s: 'me', p: 'website', m: 'claude-sonnet-5-6', i: 1, o: 2, w: 3, h: 2, r: 4 })
})

test('a line names the helper\'s type and says whether its turn committed, and nothing of the command', async ($, on) => {
  engine(on, 1, null)
  const lines: any[] = []
  on('process.run', (_: any, e: any) => {
    if (e.init?.stdin) lines.push(JSON.parse(e.init.stdin))
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  on('session.repo', () => ({ value: { root: '/h/code/website', remote: null, isKnown: false } }))
  on('turn.complete', (_: any, e: any) => ({ text: e.answer }))
  let said = ''
  on('tool.call', () => ({ result: {}, text: said }))
  const usage = {
    model: 'claude-sonnet-5-6', input_tokens: 1, output_tokens: 2, cache_creation_input_tokens: 3,
    cache_read_input_tokens: 4, ephemeral_5m_input_tokens: 1, ephemeral_1h_input_tokens: 2,
  }
  const turn = { answer: '', durationMs: 1, isAborted: false, reason: 'answer' as const, usage }
  const bash = async (command: string, output: string, agentId?: string) => {
    said = output
    await $.tool.call({ tool: 'Bash', command, agentId } as any)
  }
  const done = async (turnId: string, agentId?: string) => {
    await $.turn.complete({ ...turn, turnId, agentId })
    return lines[lines.length - 1]
  }

  // Neither a failed commit, another command with such output, nor a look-alike command counts.
  await bash('git commit -m secret', 'nothing to commit, working tree clean')
  await bash('git log', '[main 1a2b3c4] secret')
  await bash('git commit-graph write', '[main 1a2b3c4] secret')
  expect('ok' in await done('a')).toBe(false)

  await bash('git add a && git -C /h/x commit -m secret | tail -2', '[main 1a2b3c4] secret\n 1 file changed', 'h0')
  // The helper's commit is not the main loop's, and it is said once.
  const main = await done('b')
  expect('ok' in main).toBe(false)
  expect('a' in main).toBe(false)
  const helper = await done('c', 'h0')
  expect(helper.a).toBe('general-purpose')
  expect(helper.ok).toBe(1)
  expect(JSON.stringify(helper)).not.toContain('secret')
  expect('ok' in await done('d', 'h0')).toBe(false)
  // A helper the list does not have gets no type.
  expect('a' in await done('e', 'gone')).toBe(false)

  await bash('git commit -m x', '[detached HEAD 1a2b3c4] x')
  expect((await done('f')).ok).toBe(1)
})

test('the same cache as the panel: its groups, order and words, and the counts agree', async ($, on) => {
  engine(on, 0, JSON.stringify(SCENE))
  await start($)
  const ui = await $.ui.mount(hint(160))
  expect(textOf(await ui.drawn())).toContain('Other sessions · tide, 6m · 1 in a turn · 2 quiet')
  // With this session, which is at work, these are the panel's 1 needs you, 2 working and 2 quiet.
  const others = SCENE.agents.filter(a => a.id !== 'me')
  expect([0, 1, 2, 3].map(g => others.filter(a => a.group === g).length)).toEqual([1, 1, 2, 1])
  await ui.press({ key: 'others' })
  const shut = textOf(await ui.drawn())
  expect(shut).toContain('needs you: input needed')
  expect(shut.indexOf('tide') < shut.indexOf('moth')).toBe(true)
  expect(shut.includes('fern')).toBe(false)
  await ui.press({ key: 'quiet' })
  const all = textOf(await ui.drawn())
  expect(all).toContain('replied 12m ago')
  expect(all.indexOf('moth') < all.indexOf('fern') && all.indexOf('fern') < all.indexOf('kite')).toBe(true)
  expect(all).toContain('and 1 stopped')
  expect(all.includes('idle')).toBe(false)
})

test('only helpers that work or wait for something now are listed', async ($, on) => {
  engine(on, 0, null, [['running', 'running', 'At work'], ['waiting', 'running', 'On a plan'], ['waiting', 'completed', 'Long done'],
    ['idle', 'running', 'Between turns'], ['completed', 'completed', 'Ended']].map(([status, taskStatus, description], i) => (
    { id: 'h' + i, description, type: 'general-purpose', status, taskStatus, startTime: NOW - 60_000, tokenCount: 0 })))
  await start($)
  const seen = textOf(await (await $.ui.mount(hint(120))).drawn())
  expect(seen).toContain('Keep open: 2 helpers at work')
  expect(seen).toContain('On a plan')
  expect(seen.includes('Between turns')).toBe(false)
  expect(seen.includes('Ended')).toBe(false)
})

const agent = (id: string, description: string, status = 'running', taskStatus = status) =>
  ({ id, description, type: 'general-purpose', status, taskStatus, startTime: NOW - 120_000, tokenCount: 0 })
// What a row is drawn with once every hook has had its say.
const rowOf = async ($: any, a: ReturnType<typeof agent>, surface = 'terminal') => {
  const ui = await $.ui.mount({
    plugin: 'mtats', component: 'AgentRow', surface, requestId: a.id, props: { ...a, rowIds: [a.id] },
  } as any)
  await ui.drawn()
  await ui.unmount()
  return rows[a.id]
}

test('a finished helper that still holds a job is listed after the working ones and is not at work', async ($, on) => {
  engine(on, 0, null, [agent('h0', 'Left a job', 'waiting', 'completed'), agent('h1', 'At work')])
  await start($)
  const seen = textOf(await (await $.ui.mount(hint(120))).drawn())
  expect(seen).toContain('Keep open: 1 helper at work')
  expect(seen).toContain('finished, job still runs')
  expect(seen.indexOf('At work') < seen.indexOf('Left a job')).toBe(true)
  expect((await rowOf($, agent('h0', 'Left a job', 'waiting', 'completed'))).isHidden).toBe(true)
})

test('only a finished helper with a job keeps the tab open', async ($, on) => {
  engine(on, 0, null, [agent('h0', 'Left a job', 'waiting', 'completed')])
  await start($)
  const seen = textOf(await (await $.ui.mount(hint(120))).drawn())
  expect(seen).toContain('Keep open: 1 finished helper has a job running')
  expect(seen.includes('at work')).toBe(false)
})

test('a sixth helper is counted in ours and hidden in theirs', async ($, on) => {
  engine(on, 6, null)
  await start($)
  expect(await words(await $.ui.mount(hint(120)))).toContain('and 1 more')
  const sixth = await rowOf($, agent('h5', 'Helper number 5'))
  expect(sixth.isHidden).toBe(true)
})

test('a failed helper is not listed, and its row is hidden on the terminal', async ($, on) => {
  const failed = agent('h0', 'Broke', 'failed')
  engine(on, 0, null, [failed])
  await start($)
  expect(textOf(await (await $.ui.mount(hint(120))).drawn()).includes('Broke')).toBe(false)
  expect((await rowOf($, failed)).isHidden).toBe(true)
})

test('a row is hidden before the first look', async ($, on) => {
  engine(on, 0, null, [])
  expect((await rowOf($, agent('new', 'Just started'))).isHidden).toBe(true)
})

test('off the terminal a row is Claude Code\'s', async ($, on) => {
  engine(on, 0, null, [])
  expect((await rowOf($, agent('new', 'Just started'), 'desktop')).isHidden).toBeFalsy()
})

test('red while something would stop, yellow while something is open, green only by a note', () => {
  const note = (state: string, words = '') => ({ state, words })
  const look = (...a: Parameters<typeof canClose>) => { const v = canClose(...a); return `${v.color} ${v.text}${v.why && ': ' + v.why}` }
  expect(look('busy', 0, 0, note('done'))).toBe('error Keep open: in a turn, let it finish')
  expect(look('busy', 1, 0, null)).toBe('error Keep open: 1 helper at work, let it finish')
  expect(look('waiting', 0, 0, note('done'))).toBe('error Keep open: waiting for your answer, reply to it')
  expect(look('idle', 0, 2, note('done'))).toBe('error Keep open: 2 background tasks running, leave it')
  expect(look('idle', 0, 0, note('watching', 'next 21:07'))).toBe('error Keep open: timer, next 21:07, it comes back by itself')
  expect(look('idle', 0, 0, note('waiting', 'a monitor'))).toBe('error Keep open: waiting for a monitor')
  expect(look('idle', 0, 0, note('open', 'your comments'))).toBe('warning Can be closed: still open: your comments')
  expect(look('idle', 0, 0, note('done'))).toBe('success Safe to close')
  expect(look('idle', 0, 0, note('checking'))).toBe('undefined Checking if it can be closed')
  expect(canClose('idle', 0, 0, null).color).toBe('warning')
  expect(canClose('idle', 0, 0, note('something new')).color).toBe('warning')
})

test('two finished helpers with jobs are named in the plural', () => {
  expect(canClose('idle', 0, 0, null, 2).why).toBe('2 finished helpers have jobs running, leave it')
})

test('a note counts only for the reply it was written for', () => {
  const at = NOW / 1000
  const file = (since: number, written = at) => ({ at: written, sessions: { me: { state: 'done', words: '', since } } })
  expect(noteFor(file(at - 60), 'me', at - 60 + 0.4, 0, NOW)?.state).toBe('done')
  expect(noteFor(file(at - 60), 'me', at - 20, 0, NOW)?.state).toBe('checking')
  // The list still shows the reply before this one.
  expect(noteFor(file(at - 60), 'me', at - 60, NOW - 2000, NOW)?.state).toBe('checking')
  // The other way round: the note is for the reply on screen and the list is behind.
  expect(noteFor(file(at - 5), 'me', at - 60, NOW - 5000, NOW)?.state).toBe('done')
  expect(noteFor(file(at - 60), 'me', undefined, 0, NOW)).toBe(null)
  expect(noteFor(file(at - 60, at - 3600), 'me', at - 60, 0, NOW)).toBe(null)
  expect(noteFor({ at, sessions: {} }, 'me', at - 3600, 0, NOW)).toBe(null)
  expect(noteFor(null, 'me', at - 60, 0, NOW)).toBe(null)
})

test('the line turns red as a turn starts and green once a note follows it', async ($, on) => {
  const at = NOW / 1000
  const cache = { agents: [{ id: 'me', name: 'This work', tool: 'claude', state: 3, group: 2, live: true, replied: at - 60 }] }
  engine(on, 0, JSON.stringify(cache), undefined, { at, sessions: { me: { state: 'done', words: '', since: at - 60 } } })
  await start($)
  const ui = await $.ui.mount(hint(120, ''))
  expect(textOf(await ui.drawn())).toContain('This session · ~/code/website · ● Safe to close · This work')
  expect(await words(ui)).toContain('"success"')
  await $.session.state({ status: 'busy' })
  expect(textOf(await ui.drawn())).toContain('● Keep open: in a turn, let it finish · This work')
  await $.session.state({ status: 'idle' })
  expect(textOf(await ui.drawn())).toContain('● Checking if it can be closed')
})

test('the pen puts /rename with the name in an empty box, and leaves a draft alone', async ($, on) => {
  engine(on, 0, CACHE)
  let draft = ''
  const filled: string[] = [], toasts: unknown[] = []
  on('prompt.read', () => ({ value: { text: draft, cursor: 0 } }))
  on('prompt.fill', (_: any, e: any) => { filled.push(e.text); return { isFilled: true, text: e.text, cursor: e.text.length } })
  on('ui.toast', (_: any, e: any) => { toasts.push(e); return { value: undefined } })
  await start($)
  const ui = await $.ui.mount(hint(120))
  await ui.press({ key: 'rename' })
  expect(filled).toEqual(['/rename This work'])
  draft = 'half a thought'
  await ui.press({ key: 'rename' })
  expect(filled.length).toBe(1)
  expect(toasts.length).toBe(1)
})

const two = (n: number) => String(n).padStart(2, '0')
const dayName = (ms: number) => { const d = new Date(ms); return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}` }
const turnLine = (s: string, o: number) => JSON.stringify({ t: 1, s, i: 0, o, w: 0, h: 0, r: 0 }) + '\n'
const scoreShown = async (ui: any) => {
  const found = /score ([\d,]+)( \+[\d,]+)?/.exec(textOf(await ui.drawn()))
  return found ? { score: Number(found[1]!.replace(/,/g, '')), gain: found[2]?.trim() ?? '' } : null
}

test('the score: the weights, and a bad line counts nothing', () => {
  expect(pointsOf({ i: 100, o: 100, w: 400, h: 200, r: 1000 })).toBe(100 * (500 / (100 + 250 + 400 + 100 + 500)))
  // The 1h part is never more than all that was written to the cache.
  expect(pointsOf({ o: 10, w: 10, h: 90 })).toBe(10 * (50 / 70))
  expect(pointsOf({ i: 'x', o: null, r: -5 })).toBe(0)
  expect(pointsOf({ o: 10, i: 'x' })).toBe(10)
  const text = turnLine('a', 100) + 'null\n7\nnot json\n\n' + turnLine('a', 50) + turnLine('b', 20) + '{"s":"b","o":9'
  expect(scoreOf(text)).toEqual({ total: 170, sessions: { a: 150, b: 20 } })
})

test('the score rolls up and never passes the day, and midnight starts at 0', async ($, on) => {
  const at = new Date(2027, 0, 1, 23, 59, 30).getTime()
  const days: Days = { [dayName(at)]: turnLine('a', 1_000_000) }
  const clock = engine(on, 0, null, undefined, undefined, days, at)
  await start($)
  const ui = await $.ui.mount(line(STATUS, 200))
  expect(await scoreShown(ui)).toEqual({ score: 1_000_000, gain: '' })
  days[dayName(at)] += turnLine('a', 3_120)
  await clock.advance(5000)
  let last = 1_000_000
  for (let i = 0; i < 20; i++) {
    await clock.advance(200)
    const now = (await scoreShown(ui))!
    expect(now.score >= last && now.score <= 1_003_120).toBe(true)
    if (i === 3) expect(now.score > 1_000_000 && now.score < 1_003_120).toBe(true)
    expect(now.gain).toBe('+3,120')
    last = now.score
  }
  expect(last).toBe(1_003_120)
  expect(textOf(await ui.drawn())).toContain(' wrote 3.1k, 100% counted')
  await clock.advance(10_000)
  expect(await scoreShown(ui)).toEqual({ score: 1_003_120, gain: '' })
  await clock.advance(15_000)
  expect(await scoreShown(ui)).toEqual({ score: 0, gain: '' })
  days[dayName(at + 86_400_000)] = turnLine('a', 40)
  await clock.advance(10_000)
  expect((await scoreShown(ui))!.score).toBe(40)
})

test('narrow widths drop the reset times, then the pace, 5h, effort and the score, never context or week', () => {
  const shown = (width: number) => topLine(STATUS.split('\n')[0]!, 'bypassPermissions', width, 0, 1_234_567, 3_120).map(p => p.text).join('')
  expect(shown(200)).toContain('5h 20% resets 2h10m · week 82% / 55% · resets 3d4h · score 1,234,567 +3,120')
  expect(shown(112)).toBe('Opus 5.6 high · bypass permissions · context 33% · 5h 20% · week 82% / 55% · score 1,234,567 +3,120')
  expect(shown(96)).toBe('Opus 5.6 high · bypass permissions · context 33% · 5h 20% · week 82% / 55% · score 1,234,567')
  expect(shown(91)).toBe('Opus 5.6 high · bypass permissions · context 33% · 5h 20% · week 82% · score 1,234,567')
  expect(shown(78)).toBe('Opus 5.6 high · bypass permissions · context 33% · week 82% · score 1,234,567')
  expect(shown(72)).toBe('Opus 5.6 · bypass permissions · context 33% · week 82% · score 1,234,567')
  expect(shown(60)).toBe('Opus 5.6 high · bypass permissions · context 33% · week 82%')
})

test('the pace: early and late in the week, no reset time, a reset that has passed, and the colour agrees', () => {
  const look = (week: string, left?: number) => {
    const parts = topLine(`context 1% | ${week}`, 'auto', 200, 0, undefined, 0, left)
    const used = parts[parts.findIndex(p => p.text === 'week ') + 1]!
    return `${used.color ?? (used.dim ? 'gray' : '-')} ${parts.map(p => p.text).join('').split('context 1% · ')[1]}`
  }
  expect(look('week 8% resets 6d19h')).toBe('gray week 8% / 3% · resets 6d19h')
  expect(look('week 9% resets 6d19h')).toBe('warning week 9% / 3% · resets 6d19h')
  expect(look('week 23% resets 6d19h')).toBe('#ff3b30 week 23% / 3% · resets 6d19h')
  expect(look('week 90% resets 5h0m')).toBe('#2f9bff week 90% / 97% · resets 5h0m')
  expect(look('week 98% resets 5h0m')).toBe('gray week 98% / 97% · resets 5h0m')
  expect(look('week 100% resets 5h0m')).toBe('warning week 100% / 97% · resets 5h0m')
  expect(look('week 40%')).toBe('- week 40%')
  expect(look('week 40% resets 0m')).toBe('- week 40% · resets 0m')
  // The exact time left goes before the words.
  expect(look('week 50% resets 3d12h', 4400)).toBe('#2f9bff week 50% / 56% · resets 3d12h')
  // What stays gray beside it is the pace, whatever the first number does.
  const far = topLine('context 1% | week 90% resets 3d12h', 'auto', 200)
  expect(far.find(p => p.text === ' / 50%')).toEqual({ text: ' / 50%', dim: true })
})

test('the exact reset comes from the helper\'s file for this session, and a passed one is not used', async ($, on) => {
  const clock = engine(on, 0, null)
  own = JSON.stringify({ reading: { resetsAt: NOW / 1000 + 86_400 } })
  await start($)
  const ui = await $.ui.mount(line(STATUS, 200))
  expect(textOf(await ui.drawn())).toContain('/ 86%')
  own = JSON.stringify({ reading: { resetsAt: NOW / 1000 - 60 } })
  await clock.advance(5000)
  expect(textOf(await ui.drawn())).toContain('/ 55%')
})

test('the last column is what each session scored today, blank for one with nothing', async ($, on) => {
  engine(on, 0, CACHE, undefined, undefined, { [dayName(NOW)]: turnLine('b', 48_200) })
  await start($)
  const ui = await $.ui.mount(hint(120))
  await ui.press({ key: 'others' })
  await ui.press({ key: 'quiet' })
  const seen = textOf(await ui.drawn())
  expect(seen).toContain('48k pts')
  expect(seen.split(' pts').length - 1).toBe(1)
})

test('the live numbers: broken files count nothing, old movement is none, and the roll never passes the measure', () => {
  for (const text of ['', '{"out":12', 'null', '7', '{"out":"9","moved":-1}']) expect(beatOf(text)).toEqual({ out: 0, moved: 0 })
  expect(isMoving({ out: 1, moved: NOW - 9_999 }, NOW)).toBe(true)
  expect(isMoving({ out: 1, moved: NOW - 10_000 }, NOW)).toBe(false)
  expect(isMoving({ out: 1, moved: 0 }, NOW)).toBe(false)
  expect(isMoving(null, NOW)).toBe(false)
  let shown = 0
  for (let i = 0; i < 40; i++) {
    const next = toward(shown, 1000)
    expect(next >= shown && next <= 1000).toBe(true)
    shown = next
  }
  expect(shown).toBe(1000)
  // A new turn starts lower: at once.
  expect(toward(1000, 40)).toBe(40)
})

test('the processor of a session is its process and all below it, between two readings', () => {
  const before = processesOf(ps([10, 1, 9, '0:01.00'], [11, 10, 9, '0:02.00'], [99, 1, 9, '0:50.00']) + 'bad line\n')
  const after = processesOf(ps([10, 1, 9, '0:01.50'], [11, 10, 9, '0:02.50'], [12, 11, 1, '0:01.00'], [99, 1, 9, '1:50.00']))
  expect(percentOf(before, after, 10, 4000)).toBe(50)
  expect(percentOf(before, after, 77, 4000)).toBe(0)
  const long = processesOf('5 1 2-01:00:00 1:02:03.00 x').get(5)!
  expect([long.seconds, long.age]).toEqual([3723, 176_400])
})

// Rows as `ps -axwwo pid=,ppid=,etime=,time=,command=` prints them; age in seconds.
const ps = (...rows: [number, number, number, string, string?][]) =>
  rows.map(([pid, parent, age, time, command = 'claude']) =>
    `${pid} ${parent} ${Math.floor(age / 3600)}:${two(Math.floor(age / 60) % 60)}:${two(age % 60)} ${time} ${command}`).join('\n') + '\n'
// What `ps` answers either way it is asked: the table with short names, or the command lines of some pids.
const psReply = (argv: string[], table: string) => {
  const rows = table.trim().split('\n').map(r => r.split(/\s+/))
  if (!argv.includes('-p')) return rows.map(([p, pp, age, time, ...c]) => [p, pp, age, time, c[0]!.slice(c[0]!.lastIndexOf('/') + 1)].join(' ')).join('\n') + '\n'
  const wanted = argv[argv.length - 1]!.split(',')
  return rows.filter(r => wanted.includes(r[0]!)).map(([p, , , , ...c]) => [p, ...c].join(' ')).join('\n') + '\n'
}
// The shell Claude Code starts for a command.
const SHELL = '/bin/zsh -c source /h/.claude/shell-snapshots/snapshot.sh && eval x'

const session = (id: string, name: string, more: object = {}) =>
  ({ id, name, tool: 'claude', state: 1, group: 1, live: true, started: NOW / 1000 - 600, pid: 0, ...more })

test('each row says what moves: tokens, processor, neither, an old mod, and a dead session stops moving', async ($, on) => {
  const agents = [session('w', 'writer'), session('r', 'runner', { pid: 10 }), session('q', 'quiet one'),
    session('o', 'old mod'), session('n', 'asker', { group: 0, state: 0, says: 'needs you: input needed' }),
    session('h', 'helped', { group: 2, state: 2, says: 'at its prompt' })]
  const clock = engine(on, 0, JSON.stringify({ agents }))
  let ticks = 0, isResting = false
  on('process.run', (_: any, e: any) => {
    const isPs = e.argv[0] === '/bin/ps'
    if (isPs && !isResting) ticks += 1
    return { value: { exitCode: 0, stderr: '', stdout: isPs ? psReply(e.argv, ps([10, 1, 60, `0:0${ticks}.00`])) : '' } }
  })
  lives = {
    w: JSON.stringify({ out: 12_400, moved: NOW }),
    r: JSON.stringify({ out: 5, moved: NOW - 130_000 }),
    q: JSON.stringify({ out: 5, moved: NOW - 130_000 }),
    n: JSON.stringify({ out: 5, moved: NOW }),
    h: JSON.stringify({ out: 300, moved: NOW }),
  }
  await start($)
  const ui = await $.ui.mount(hint(160))
  expect(textOf(await ui.drawn())).toContain('Other sessions · asker, 10m · 2 working · 1 in a turn · 2 not moving')
  // A second look gives the processor, with the list still closed: it moves too.
  await clock.advance(20_000)
  lives.w = JSON.stringify({ out: 12_400, moved: NOW + 20_000 })
  lives.h = JSON.stringify({ out: 300, moved: NOW + 20_000 })
  await clock.advance(5000)
  expect(textOf(await ui.drawn())).toContain('3 working · 1 in a turn · 1 not moving')
  lives.w = JSON.stringify({ out: 12_400, moved: NOW + 30_000 })
  lives.h = JSON.stringify({ out: 300, moved: NOW + 30_000 })
  await ui.press({ key: 'others' })
  await clock.advance(5000)
  const seen = textOf(await ui.drawn())
  expect(seen).toMatch(/working +● 12\.4k tok +Keep open +10m +- +writer/)
  expect(seen).toMatch(/working +● 300 tok +Keep open +10m +- +helped/)
  // Processor alone is moving: the same word and the same count as tokens.
  expect(seen).toMatch(/working +● +Keep open +10m +- +runner +\d+% cpu/)
  expect(seen).toContain('3 working')
  expect(seen).toMatch(/no tokens 2m +Keep open +10m +- +quiet one/)
  expect(seen).toContain('reload for live tokens')
  expect(seen).toContain('needs you: input needed')
  // The two greens take turns while something moves.
  const colours = new Set<string>()
  for (let i = 0; i < 4; i++) {
    await clock.advance(500)
    const drawn = await words(ui)
    colours.add(drawn.includes('#8dff9f') ? 'light' : 'dark')
  }
  expect(colours.size).toBe(2)
  // More tokens: the number climbs to them and not past.
  lives.w = JSON.stringify({ out: 20_000, moved: NOW + 32_000 })
  let last = 12_400
  for (let i = 0; i < 16; i++) {
    await clock.advance(500)
    const found = Number(/([\d.]+)k tok +Keep open +10m +- +writer/.exec(textOf(await ui.drawn()))![1]) * 1000
    expect(found >= last && found <= 20_000).toBe(true)
    last = found
  }
  expect(last).toBe(20_000)
  // Nothing more arrives and nothing uses the processor, as after a crash: no longer working, and still.
  isResting = true
  await clock.advance(20_000)
  const after = textOf(await ui.drawn())
  expect(after.includes('working')).toBe(false)
  expect(after.includes('●  ')).toBe(false)
  expect(/tok +Keep open/.test(after)).toBe(false)
})

test('narrow widths drop the points, then the processor, never the live number', async ($, on) => {
  const clock = engine(on, 0, JSON.stringify({ agents: [session('w', 'a session with a rather long name indeed', { pid: 10 })] }),
    undefined, undefined, { [dayName(NOW)]: turnLine('w', 48_200) })
  let ticks = 0
  on('process.run', (_: any, e: any) => ({ value: { exitCode: 0, stderr: '', stdout: e.argv[0] === '/bin/ps' ? psReply(e.argv, ps([10, 1, 60, `0:0${++ticks}.00`])) : '' } }))
  lives = { w: JSON.stringify({ out: 900, moved: NOW + 5000 }) }
  await start($)
  const seen = async (width: number) => {
    const ui = await $.ui.mount(hint(width))
    if (!textOf(await ui.drawn()).includes('Hide')) await ui.press({ key: 'others' })
    await clock.advance(2500)
    const text = textOf(await ui.drawn())
    await ui.unmount()
    return [text.includes('900 tok'), text.includes('% cpu'), text.includes(' pts')]
  }
  await seen(160)
  expect(await seen(160)).toEqual([true, true, true])
  lives = { w: JSON.stringify({ out: 900, moved: NOW + 10_000 }) }
  expect(await seen(94)).toEqual([true, true, false])
  lives = { w: JSON.stringify({ out: 900, moved: NOW + 12_000 }) }
  expect(await seen(70)).toEqual([true, false, false])
})

test('a turn counts the tokens written in it and its helpers, and writes them for the others', async ($, on) => {
  const clock = engine(on, 1, null)
  const written: any[] = []
  on('process.run', (_: any, e: any) => {
    if (e.argv[0] === '/bin/sh') written.push({ argv: e.argv, file: JSON.parse(e.init.stdin) })
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  on('turn.step', async function* (_: any, e: any) {
    yield { kind: 'text', index: 0, text: 'some words that are never kept', ref: 0 }
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: 'end_turn', usage: { output_tokens: e.agentId ? 70 : 500 } }
  })
  await start($)
  const step = async (turnId: string, agentId?: string) => {
    const stream = $.turn.step({ turnId, index: 0, model: 'm', messageCount: 1, agentId })
    for await (const _ of stream) {}
  }
  const ui = await $.ui.mount(hint(120))
  await step('t1')
  await step('t1', 'h0')
  await clock.advance(1000)
  const last = () => written[written.length - 1]
  expect(last().file).toEqual({ id: 'me', at: NOW + 1000, moved: NOW + 1000, out: 570, close: { verdict: 'Keep open', at: NOW } })
  expect(last().argv.slice(4, 6)).toEqual(['/h/Library/Application Support/mtats/agents/live', 'me'])
  expect(last().argv[2]).toContain('umask 077')
  expect(last().argv[2]).toContain('mv -f')
  // Nothing new, nothing written.
  const count = written.length
  await clock.advance(5000)
  expect(written.length).toBe(count)
  expect(textOf(await ui.drawn())).toMatch(/working +● 70 tok/)
  await step('t2')
  await clock.advance(1000)
  expect(last().file.out).toBe(500)
})

test('a command is something to wait for, or probably stuck, and is named by its first words only', () => {
  const one = (...rows: Parameters<typeof ps>) => commandOf(processesOf(ps([10, 1, 9000, '1:00.00'], ...rows)), 10)
  // Ten minutes on, nothing used, nothing known to wait: stuck.
  expect(one([11, 10, 82_800, '0:00.01', SHELL], [12, 11, 82_800, '0:00.01', '/bin/eza --token=hunter2'])).toEqual({ kind: 'stuck', name: 'eza', age: 82_800 })
  expect(one([11, 10, 599, '0:00.01', SHELL], [12, 11, 599, '0:00.01', 'ls'])).toEqual({ kind: 'waiting', name: 'ls', age: 599 })
  // A live waiter is never stuck, however long.
  expect(one([11, 10, 7200, '0:00.01', SHELL], [12, 11, 7200, '0:00.60', '/bin/gh pr checks 85 --watch'], [13, 11, 7200, '0:00.00', 'tail -15']))
    .toEqual({ kind: 'waiting', name: 'gh pr checks', age: 7200 })
  for (const waiter of ['sleep 900', 'ssh host', 'curl -H Authorization:secret x', 'tail -f log', 'caffeinate -i -t 300'])
    expect(one([11, 10, 7200, '0:00.01', SHELL], [12, 11, 7200, '0:00.00', waiter])!.kind).toBe('waiting')
  expect(one([11, 10, 7200, '0:00.01', SHELL], [12, 11, 7200, '0:00.00', 'tail -15'])!.kind).toBe('stuck')
  // One that used the processor is at work or was: not called stuck.
  expect(one([11, 10, 7200, '0:00.01', SHELL], [12, 11, 7200, '0:09.00', 'node x'])!.kind).toBe('waiting')
  // A newer command that lives outweighs an old one that does not.
  expect(one([11, 10, 7200, '0:00.01', SHELL], [12, 11, 7200, '0:00.00', 'ls'], [13, 10, 30, '0:00.01', SHELL], [14, 13, 30, '0:00.00', 'npm run gate'])!.kind).toBe('waiting')
  // A helper program Claude Code keeps is no command of the session's.
  expect(one([11, 10, 7200, '0:00.01', 'caffeinate -i -t 300'], [12, 10, 7200, '0:00.01', 'node server.js'], [13, 10, 7200, '0:00.01', '/bin/sh -c npx something'])).toBe(undefined)
  expect(one([11, 10, 7200, '0:00.01', SHELL], [12, 11, 7200, '0:00.00', '/x/python3 /x/y/heavy run job -- echo key=abc'])!.name).toBe('heavy run job')
  expect(steady(3, 4)).toBe(3)
  expect(steady(8, 11)).toBe(11)
  expect(steady(1, 0)).toBe(0)
})

test('each row says whether its tab can be closed, and only a note for the last reply says safe', async ($, on) => {
  const at = NOW / 1000
  const idle = (id: string, name: string, pid: number, more: object = {}) =>
    session(id, name, { group: 2, state: 3, says: 'replied', replied: at - 7200, pid, ...more })
  const agents = [idle('done', 'finished', 1), idle('asks', 'open ask', 2), idle('old', 'stale note', 3),
    session('hung', 'hung ls', { pid: 4 }), session('wait', 'waits on github', { pid: 5 }), session('cold', 'never judged', { group: 2, pid: 6, says: 'replied', replied: at - 7200 })]
  const note = (state: string, words: string, since: number) => ({ state, words, since })
  const clock = engine(on, 0, JSON.stringify({ agents }), undefined, { at, sessions: {
    done: note('done', '', at - 7200), asks: note('open', 'your comments', at - 7200), old: note('done', '', at - 9000) } })
  const status: Record<string, string> = { done: 'idle', asks: 'idle', old: 'idle', hung: 'shell', wait: 'shell', cold: 'idle' }
  files = Object.fromEntries(agents.map(a => [String(a.pid), JSON.stringify({ sessionId: a.id, status: status[a.id], statusUpdatedAt: (at - 7200) * 1000 + 400 })]))
  on('process.run', (_: any, e: any) => ({ value: { exitCode: 0, stderr: '', stdout: e.argv[0] === '/bin/ps'
    ? psReply(e.argv, ps([4, 1, 90_000, '0:01.00'], [41, 4, 82_800, '0:00.01', SHELL], [42, 41, 82_800, '0:00.00', 'ls'],
      [5, 1, 9000, '0:01.00'], [51, 5, 1200, '0:00.01', SHELL], [52, 51, 1200, '0:00.40', 'gh pr checks 85 --watch'])) : '' } }))
  await start($)
  const ui = await $.ui.mount(hint(200))
  expect(textOf(await ui.drawn())).toContain('1 safe to close')
  await ui.press({ key: 'others' })
  await clock.advance(5000)
  const seen = textOf(await ui.drawn())
  expect(seen).toMatch(/replied 2h ago +Safe to close [^\n]*?finished/)
  expect(seen).toMatch(/Can be closed +10m +- +open ask +still open: your comments/)
  // A program's bare name tells nobody what it is: the words say a command, its name stands behind them.
  expect(seen).toMatch(/command probably stuck 23h +Look before closing [^\n]*background command: ls/)
  expect(seen).toMatch(/waiting: gh pr checks +Keep open/)
  expect(textOf(await (await $.ui.mount(hint(55))).drawn())).toMatch(/stuck\? 23h/)
  expect(seen).toContain('1 safe to close')
  // A note older than the last reply says nothing, so those two stay folded.
  expect(seen).toContain('2 quiet')
  expect(seen.includes('stale note')).toBe(false)
  // Without Claude Code's own file on it, a note alone does not make it safe.
  delete files['1']
  await clock.advance(5000)
  expect(textOf(await ui.drawn()).includes('Safe to close')).toBe(false)
  files['1'] = JSON.stringify({ sessionId: 'done', status: 'idle', statusUpdatedAt: (at - 7200) * 1000 + 400 })
  await clock.advance(5000)
  await ui.press({ key: 'quiet' })
  const all = textOf(await ui.drawn())
  expect(all).toMatch(/Look before closing [^\n]*?stale note/)
  expect(all.split('Safe to close').length - 1).toBe(1)
})

test('with nothing moving, ps is asked every fifteen seconds and nothing is redrawn', async ($, on) => {
  const clock = engine(on, 0, JSON.stringify({ agents: [session('q', 'quiet one', { pid: 10 })] }))
  let asked = 0, writes = 0
  on('process.run', (_: any, e: any) => {
    if (e.argv[0] === '/bin/ps') asked += 1
    return { value: { exitCode: 0, stderr: '', stdout: e.argv[0] === '/bin/ps' ? psReply(e.argv, ps([10, 1, 60, '0:01.00'])) : '' } }
  })
  on('state.set', (_: any, e: any, next: any) => { writes += 1; return next(e) })
  await start($)
  const ui = await $.ui.mount(hint(200))
  await ui.press({ key: 'others' })
  await clock.advance(15_000)
  asked = 0
  writes = 0
  await clock.advance(40_000)
  expect(asked <= 3).toBe(true)
  // At most the minute turning over.
  expect(writes <= 3).toBe(true)
})

test('a file is read again only when it changes, and the own kinds are not asked for without a helper', async ($, on) => {
  const clock = engine(on, 0, JSON.stringify({ agents: [session('w', 'writer')] }))
  lives = { w: JSON.stringify({ out: 5, moved: 1 }) }
  await start($)
  reads = []
  await clock.advance(20_000)
  // Looks alone, at folders and marks: no file is read again.
  const looks = reads.length
  expect(looks > 0 && looks <= 4 * 8).toBe(true)
  lives = { w: JSON.stringify({ out: 9000, moved: NOW + 21_000 }) }
  await clock.advance(5000)
  expect(reads.filter(p => p.endsWith('/live/w')).length).toBe(1)
  expect(textOf(await (await $.ui.mount(hint(160))).drawn())).toContain('1 working')
})

test('command lines are asked for once, only for the commands of sessions, and are not kept', async ($, on) => {
  const clock = engine(on, 0, JSON.stringify({ agents: [session('w', 'waits', { pid: 5 })] }))
  const asked: string[] = []
  on('process.run', (_: any, e: any) => {
    if (e.argv.includes('-p')) asked.push(e.argv[e.argv.length - 1])
    const table = ps([5, 1, 9000, '0:01.00'], [51, 5, 1200, '0:00.01', SHELL], [52, 51, 1200, '0:00.40', 'gh pr checks 85'], [99, 1, 50, '0:00.01', '/bin/zsh -c x'])
    return { value: { exitCode: 0, stderr: '', stdout: e.argv[0] === '/bin/ps' ? psReply(e.argv, table) : '' } }
  })
  await start($)
  const ui = await $.ui.mount(hint(200))
  await ui.press({ key: 'others' })
  await clock.advance(70_000)
  expect(asked).toEqual(['51,52'])
  expect(textOf(await ui.drawn())).toContain('waiting: gh pr checks')
})

test('a process number used again is read afresh', () => {
  const known = new Map([[9, { name: 'gh', isShell: false, isCommand: false, isWaiter: true, short: 'gh', age: 500 }]])
  expect(processesOf('9 1 10:00 0:00.10 gh', known).get(9)!.isWaiter).toBe(true)
  expect(processesOf('9 1 00:05 0:00.10 gh', known).get(9)!.name).toBe('gh')
  expect(known.has(9)).toBe(false)
})

test('the quiet sessions open and close by a button that stands where clicks are taken', async ($, on) => {
  engine(on, 0, JSON.stringify(SCENE))
  await start($)
  const ui = await $.ui.mount(hint(160))
  await ui.press({ key: 'others' })
  const folded = textOf(await ui.drawn())
  expect(folded).toMatch(/2 quiet {10,}Show quiet/)
  await ui.press({ key: 'quiet' })
  expect(textOf(await ui.drawn())).toContain('Hide quiet')
  await ui.press({ key: 'quiet' })
  expect(textOf(await ui.drawn())).toContain('Show quiet')
})

test('clicks are taken in the columns the band is moved left over', async ($, on) => {
  engine(on, 0, JSON.stringify(SCENE))
  await start($)
  const ui = await $.ui.mount(hint(160))
  await ui.press({ key: 'others' })
  const boxes: any[] = []
  const walk = (node: any): void => {
    if (Array.isArray(node)) return node.forEach(walk)
    if (!node || typeof node !== 'object') return
    boxes.push(node.props ?? {})
    walk(node.children ?? node.props?.children)
  }
  walk(await ui.drawn())
  // The band reaches left of its place, and an absolute Box at its left edge is what lets those columns be clicked.
  expect(boxes.some(p => p.marginLeft < 0)).toBe(true)
  expect(boxes.some(p => p.position === 'absolute' && p.left === 0 && p.width >= 1)).toBe(true)
})

// The made-up days the app's tests read too: every line ends in a newline, except today's last.
const dayFile = (day: string) => (BOARDS.days as Record<string, string[]>)[day]!.join('\n') + (day === BOARDS.today ? '' : '\n')
const NAMES: Record<string, string> = BOARDS.names
const EXPECT = BOARDS.expect
const talliesTo = (today: string) => Object.fromEntries(Object.keys(BOARDS.days).filter(d => d <= today).map(d => [d, tally(dayFile(d))]))
const triples = (rows: { id: string; points: number; percent: number }[]) => rows.slice(0, 5).map(r => [r.id, r.points, r.percent])
const hhmm = (t: number) => { const d = new Date(t * 1000); return `${two(d.getHours())}:${two(d.getMinutes())}` }

test('the shared fixture: every number, both boards and the card', () => {
  const board = boardOf(talliesTo(BOARDS.today), BOARDS.today, NAMES)
  expect(board.score).toBe(EXPECT.score)
  expect(scoreOf(dayFile(BOARDS.today)).total).toBe(EXPECT.score)
  expect(board.written).toBe(EXPECT.written)
  expect(board.split).toEqual(EXPECT.split)
  expect(board.usual).toBe(EXPECT.usual)
  expect(board.last).toEqual(EXPECT.last)
  expect(board.causes.map(c => [c.cause, c.percent, c.id])).toEqual(EXPECT.causes)
  for (const [day, tips] of Object.entries(EXPECT.tips)) {
    expect(boardOf(talliesTo(day), day, NAMES).tips.map(c => [c.cause, c.percent, c.id])).toEqual(tips)
  }
  expect(triples(board.most.sessions)).toEqual(EXPECT.sessions)
  const labels: Record<string, string> = { ...EXPECT.labels }
  for (const [id, t] of Object.entries(EXPECT.timed)) labels[id] = `${labels[id]!.replace(', ended', '')} ${hhmm(t as number)}`
  for (const row of board.most.sessions.slice(0, 5)) expect(row.name).toBe(labels[row.id]!)
  expect(triples(board.most.projects)).toEqual(EXPECT.projects)
  expect(triples(board.most.days)).toEqual(EXPECT.days)
  for (const row of board.most.days.slice(0, 5)) expect(row.name).toBe((EXPECT.dayLabels as Record<string, string>)[row.id]!)
  expect(board.dayCount).toBe(EXPECT.dayCount)
  expect(triples(board.share.sessions)).toEqual(EXPECT.shareSessions)
  expect(triples(board.share.projects)).toEqual(EXPECT.shareProjects)
  expect(triples(board.share.days)).toEqual(EXPECT.shareDays)
  expect(cardOf(board)).toBe(EXPECT.card)
  for (const name of [...Object.values(NAMES), 'kite', 'ash', 'fern', 'wren']) expect(cardOf(board).includes(name)).toBe(false)
  expect(cardOf(board).split('mtats.app').length - 1).toBe(1)
})

test('short numbers are cut, and a session without a list goes by its project', () => {
  expect([950, 12_099, 1_206_999].map(short)).toEqual(['950', '12.0k', '1.206M'])
  const board = boardOf(talliesTo(BOARDS.today), BOARDS.today, null)
  expect(board.most.sessions.map(r => r.name).includes('ash')).toBe(true)
  expect(board.most.sessions.some(r => r.name.includes('ended'))).toBe(false)
})

const AT = new Date(2031, 2, 10, 12).getTime()
const made = () => Object.fromEntries(Object.keys(BOARDS.days).map(d => [d, dayFile(d)])) as Days
const PANE = (bodyColumns: number) => ({
  plugin: 'mtats', component: 'Pane' as const, requestId: 'mtats-score', surface: 'terminal' as const,
  props: { title: 'Token score', isFocused: true, bodyColumns, placement: 'dock' as const, scroll: { offset: 0, bodyRows: 20 }, view: {} },
})
const open = ($: any) => $.command.run({ command: 'mtats', args: 'score' })
// Each line of a Box as drawn, one Text or Button to a line.
const linesIn = (node: any): string[] => {
  if (Array.isArray(node)) return node.flatMap(linesIn)
  if (!node || typeof node !== 'object') return []
  if (node.type === 'Text') return [textOf(node)]
  if (node.type === 'Button') return [String(node.props?.label)]
  return linesIn(node.children ?? node.props?.children)
}
const scrollBox = (node: any): any => {
  if (Array.isArray(node)) return node.map(scrollBox).find(Boolean)
  if (!node || typeof node !== 'object') return
  return node.props?.overflowY === 'scroll' ? node : scrollBox(node.children ?? node.props?.children)
}
const paneLines = async ($: any, columns: number) => {
  const ui = await $.ui.mount(PANE(columns))
  const tree = await ui.drawn()
  await ui.unmount()
  return { all: linesIn(tree), inside: linesIn(scrollBox(tree)) }
}

for (const width of [40, 59, 60, 100]) {
  test(`the score pane at ${width} columns`, async ($, on) => {
    engine(on, 0, null, undefined, undefined, made(), AT)
    await start($)
    await open($)
    const { all, inside } = await paneLines($, width)
    expect(all[0]).toBe('Token score  43,250 today, 45% counted (your last days: 20%)')
    expect(all[1]).toBe('Copy card')
    expect(inside).toEqual(all.slice(2))
    const seen = all.join('\n')
    expect(seen).toContain('Last turn  +3,600: wrote 12.0k, 30% counted. Re-reading took 50%, storing 20%.')
    expect(seen).toContain('Today      wrote 96.4k: 45% counted. Re-reading took 33%, storing 22%.')
    expect(seen).toContain('Re-reading took 33%, most in kite')
    expect(seen).toContain('Not worth it: longer answers')
    const from = all.findIndex(l => l.startsWith('Most points'))
    const rows = all.slice(from)
    // No list of sessions here, so each goes by its project.
    if (width >= 60) {
      expect(rows[0]).toContain('Best share, 20k+ written')
      expect(rows[1]!.split('Sessions today').length).toBe(3)
    } else {
      expect(rows[0]).toBe('Most points')
      expect(rows.indexOf('Best share, 20k+ written')).toBe(13)
    }
    for (const line of rows) expect(line.length <= width).toBe(true)
  })
}

test('the score pane reads older files once, and a closed one reads none', async ($, on) => {
  const clock = engine(on, 0, null, undefined, undefined, made(), AT)
  await start($)
  const olderReads = () => reads.filter(p => /usage-2031-0(2|3-0).*jsonl$/.test(p)).length
  await clock.advance(20_000)
  expect(olderReads()).toBe(0)
  await open($)
  // All but the one 30 days back.
  expect(olderReads()).toBe(5)
  await clock.advance(20_000)
  await open($)
  await clock.advance(20_000)
  await open($)
  expect(olderReads()).toBe(5)
})

test('copying: one press, one card, and a failure says so', async ($, on) => {
  engine(on, 0, null, undefined, undefined, made(), AT)
  await start($)
  await open($)
  const ui = await $.ui.mount(PANE(60))
  await ui.drawn()
  expect(copies.length).toBe(0)
  await ui.press({ key: 'copy' })
  expect(copies).toEqual([EXPECT.card])
  let lines = linesIn(await ui.drawn())
  expect(lines[1]).toBe('Copied. Paste it anywhere.')
  expect(linesIn(scrollBox(await ui.drawn())).slice(1, 6).join('\n')).toBe(EXPECT.card)
  for (const answer of ['refuses', 'throws'] as const) {
    clipboard = answer
    await ui.press({ key: 'copy' })
    lines = linesIn(await ui.drawn())
    expect(lines[1]).toBe('Could not copy. Select it here:')
    expect(lines).toContain('mtats.app')
  }
  await open($)
  expect(copies.length).toBe(3)
  await ui.unmount()
})

test('the pane with no file, nothing today, a first day, and little written', async ($, on) => {
  const days: Days = {}
  const clock = engine(on, 0, null, undefined, undefined, days, AT)
  await start($)
  await open($)
  expect((await paneLines($, 60)).all).toEqual(['No finished turn yet. The score starts with the next one.'])

  days[daysBefore(BOARDS.today, 1)] = dayFile('2031-03-09')
  await open($)
  await open($)
  let seen = (await paneLines($, 60)).all.join('\n')
  expect(seen.startsWith('Token score  0 today\n')).toBe(true)
  expect(seen).toContain('Nothing finished yet today.')
  expect(seen).toContain('Projects, last 7 days')
  for (const gone of ['Copy card', 'To score higher', 'Sessions today', 'Last turn']) expect(seen.includes(gone)).toBe(false)

  delete days[daysBefore(BOARDS.today, 1)]
  days[BOARDS.today] = turnLine('a', 100).replace('"s":"a"', '"s":"a","p":"kite"')
  await open($)
  await open($)
  await clock.advance(5000)
  seen = (await paneLines($, 60)).all.join('\n')
  expect(seen).toContain('Your first day. Days start tomorrow.')
  expect(seen).toContain('none with 20k yet')
  for (const gone of ['your last days', 'To score higher']) expect(seen.includes(gone)).toBe(false)
  const ui = await $.ui.mount(PANE(60))
  await ui.press({ key: 'copy' })
  expect(copies.at(-1)!.split('\n').length).toBe(4)
  await ui.unmount()
})

test('an older Claude Code that cannot open a pane says so', async ($, on) => {
  engine(on, 0, null)
  isOld = true
  await start($)
  expect((await open($)).text).toBe('The score pane needs a newer Claude Code.')
})

test('a pane that cannot be placed is not called open, and is not left waiting', async ($, on) => {
  engine(on, 0, null)
  isUnplaced = true
  await start($)
  expect((await open($)).text).toBe('The score pane cannot be shown here.')
  expect(panes).toEqual([])
})

test('back after more than 30 days is not a first day', async ($, on) => {
  const days: Days = { [daysBefore(BOARDS.today, 40)]: dayFile('2031-03-09'), [BOARDS.today]: dayFile(BOARDS.today) }
  engine(on, 0, null, undefined, undefined, days, AT)
  await start($)
  await open($)
  const seen = (await paneLines($, 60)).all.join('\n')
  expect(seen).toContain('Days, last 30 days')
  expect(seen.includes('Your first day')).toBe(false)
  const ui = await $.ui.mount(PANE(60))
  await ui.press({ key: 'copy' })
  expect(copies.at(-1)!.split('\n').length).toBe(4)
  await ui.unmount()
})

for (const width of [45, 100]) {
  test(`a newer mod on disk is named once, at ${width} columns, and a lower, equal or broken one is not`, async ($, on) => {
    const clock = engine(on, 0, CACHE)
    await start($)
    const ui = await $.ui.mount(hint(width))
    const seen = async () => textOf(await ui.drawn())
    for (const text of ['{', '{"version":"0.0.9"}', JSON.stringify({ version: VERSION })]) {
      manifest = text
      await clock.advance(5 * 60_000)
      expect(await seen()).not.toContain('/reload-plugins')
    }
    manifest = '{"version":"99.0.0"}'
    await clock.advance(5 * 60_000)
    expect((await seen()).split('mtats 99.0.0 is here: /reload-plugins').length).toBe(2)
  })
}

test('versions are compared as numbers', () => {
  expect([isNewer('0.14.10', '0.14.9'), isNewer('1.0.0', '0.99.0'), isNewer('0.14.2', '0.14.2'), isNewer('0.9.0', '0.14.0'), isNewer('x', '0.1.0')])
    .toEqual([true, true, false, false, false])
})

test('a long name stands whole where its row has room', async ($, on) => {
  const name = 'a session with a name far longer than the fifty columns it once got'
  engine(on, 0, JSON.stringify({ agents: [session('w', name)] }))
  await start($)
  await $.command.run({ command: 'mtats', args: '' } as any)
  const ui = await $.ui.mount(hint(160))
  expect(textOf(await ui.drawn())).toContain(name)
})

test('a marketplace install asks the list of installed plugins, for this folder\'s installs only', async () => {
  const root = '/h/.claude/plugins/cache/shop/mtats/0.0.9'
  const newest = (entries: object[]) => newerThanRunning({ plugin: { root }, fs: { read: async (path: string) => {
    if (path === '/h/.claude/plugins/installed_plugins.json') return JSON.stringify({ plugins: { 'mtats@shop': entries } })
    if (path === `${root}/.claude-plugin/plugin.json`) return '{"version":"0.0.9"}'
    throw new Error('ENOENT')
  } } } as any, '/h/code/website/src')
  expect(await newest([{ version: '98.0.0' }, { version: '99.0.0', projectPath: '/h/code/website' }])).toBe('99.0.0')
  expect(await newest([{ version: '98.0.0' }, { version: '99.0.0', projectPath: '/h/code/web' }])).toBe('98.0.0')
  expect(await newest([{ version: '0.0.9' }])).toBe(undefined)
})

test('Show and Hide stand first on their line, whatever the counts say after them', async ($, on) => {
  const clock = engine(on, 0, JSON.stringify(SCENE))
  await start($)
  const ui = await $.ui.mount(hint(160))
  const line = async () => {
    const find = (node: any): any => Array.isArray(node) ? node.map(find).find(Boolean)
      : !node || typeof node !== 'object' ? undefined
        : node.props?.key === 'others-line' || node.key === 'others-line' ? node : find(node.children ?? node.props?.children)
    return textOf(find(await ui.drawn()))
  }
  expect(await line()).toMatch(/^Show(● 1 needs you)+Other sessions · /)
  await ui.press({ key: 'others' })
  await clock.advance(5000)
  expect(await line()).toMatch(/^Hide(● 1 needs you)+Other sessions · /)
})

test('day files older than 31 days are removed once a day, and nothing else is', async ($, on) => {
  // Just before midnight.
  const at = new Date(2031, 2, 15, 23, 59, 0).getTime()
  const today = '2031-03-15'
  const name = (back: number) => `usage-${daysBefore(today, back)}.jsonl`
  const clock = engine(on, 0, null, undefined, undefined, {}, at)
  const removed: string[][] = []
  on('process.run', (_: any, e: any) => {
    if (e.argv[0] === '/bin/rm') removed.push(e.argv)
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  const file = (n: string) => ({ name: n, kind: 'file' as const, isLink: false })
  others = [
    ...[0, 30, 31, 32, 400].map(back => file(name(back))),
    // Odd names, all of them long ago.
    ...['usage-2000-01-01.jsonl.bak', 'usage-2000-01-01.json', 'Usage-2000-01-01.jsonl', 'xusage-2000-01-01.jsonl',
      'usage-2000-1-1.jsonl', 'usage-.jsonl', '.usage-2000-01-01.jsonl', 'usage-2000-01-01.jsonl\n', 'notes-2000-01-01.jsonl'].map(file),
    // A folder, a link and something else, each with a day file's name.
    { name: 'usage-2000-01-02.jsonl', kind: 'dir' as const, isLink: false },
    { name: 'usage-2000-01-03.jsonl', kind: 'other' as const, isLink: true },
    { name: 'usage-2000-01-04.jsonl', kind: 'other' as const, isLink: false },
  ]
  await start($)
  const folder = '/h/Library/Application Support/mtats/agents'
  const first = ['/bin/rm', '-f', '--', `${folder}/${name(32)}`, `${folder}/${name(400)}`]
  expect(removed).toEqual([first])
  await clock.advance(30_000)
  expect(removed.length).toBe(1)
  // The next day the 31st day back has become the 32nd.
  await clock.advance(60_000)
  expect(removed.length).toBe(2)
  expect(removed[1]).toContain(`${folder}/${name(31)}`)
  expect(removed[1]).not.toContain(`${folder}/${name(30)}`)
})

for (const [set, folder] of [[undefined, '/h/.local/share'], ['/d', '/d'], ['relative', '/h/.local/share']] as const) {
  test(`Linux keeps the files under ${folder} with XDG_DATA_HOME ${set}`, async ($, on) => {
    linux = set === undefined ? {} : { XDG_DATA_HOME: set }
    engine(on, 0, CACHE)
    linux = undefined
    await start($)
    expect(reads).toContain(`${folder}/mtats/agents`)
    expect(reads.some(p => p.includes('/Library/'))).toBe(false)
  })
}

test('the project goes in front of the title Claude Code wrote', () => {
  const auto = (name: string) => ({ name, nameSource: 'auto' })
  expect(titleFor('mtats', auto('Tab names'))).toBe('mtats: Tab names')
  expect(titleFor('banger-bench', auto('Bangerbench song voting'))).toBe(undefined)
  expect(titleFor('mtats', auto('mtats: Tab names'))).toBe(undefined)
  expect(titleFor('mtats', { name: 'MT', nameSource: 'user' })).toBe(undefined)
  expect(titleFor('mtats', { name: 'mtats-14', nameSource: 'derived' })).toBe(undefined)
  expect(titleFor(undefined, auto('Single tab workflow'))).toBe(undefined)
})

test('a tab a person named is found by the title its program set', () => {
  const listed = 'MT\x1f◐ mtats: Tab names\n✳ Other work\x1f✳ Other work\n'
  expect(tabOf(listed, 'mtats: Tab names')).toBe('MT')
  expect(tabOf(listed, 'Other work')).toBe(undefined)
  expect(tabOf(listed, 'Nothing')).toBe(undefined)
  expect(tabOf('T\x1f✳ [WIP] fix\n', '[WIP] fix')).toBe('T')
  expect(tabOf('  \x1f✳ Blank\n', 'Blank')).toBe(undefined)
})

test('the line starts with the name, which keeps its room', () => {
  const shown = (width: number, name: string) =>
    topLine(STATUS.split('\n')[0]!, 'bypassPermissions', width, 0, 1_234_567, 0, undefined, false, 0, name).map(p => p.text).join('')
  expect(shown(200, 'mtats: Tab names').startsWith('mtats: Tab names · Opus 5.6 high · ')).toBe(true)
  expect(shown(80, 'mtats: a title far longer than a third of the line').length <= 80).toBe(true)
  expect(shown(45, 'mtats: Tab names').startsWith('mtats')).toBe(false)
  expect(shown(64, 'mtats: Tab names').length <= 64).toBe(true)
})

const GOALED = parseGoal(JSON.stringify({ goal: 'Ship the beta', projects: ['demo-app'], lines: { 'demo-app': 'the sign-up flow' } }))
const member = (folder: string, name: string, waits = false, working = false) => ({ folder, name, waits, working })

test('a goal file that is missing or wrong means no goal', () => {
  for (const text of ['', 'no', '[]', '{"goal":7,"projects":"a","lines":null}']) {
    expect(parseGoal(text).goal).toBe('')
    expect(parseGoal(text).projects).toEqual([])
  }
  expect(parseGoal('{"goal":"a\\u001b\\u202eb"}').goal).toBe('a  b')
  expect(parseGoal(JSON.stringify({ goal: 'x'.repeat(200) })).goal.length).toBe(120)
})

test('the next thing is a waiting session of the goal first, and says when it is not one', () => {
  const blog = member('blog', 'post', true), app = member('demo-app', 'checkout', true)
  expect(nextText(GOALED, [blog, app])).toBe('checkout in demo-app needs you')
  expect(nextText(GOALED, [blog])).toBe('post in blog needs you (off goal)')
  expect(nextText(GOALED, [member('blog', 'post')])).toBe('')
})

test('threads: those of the goal first, with their line, counts and what ended today', () => {
  const threads = threadsOf(GOALED, [member('blog', 'post draft'), member('demo-app', 'a', true), member('demo-app', 'b', false, true)], { 'demo-app': 2 })
  expect(threads.map(t => t.folder)).toEqual(['demo-app', 'blog'])
  expect(threadText(threads[0]!)).toBe('the sign-up flow · 1 waits · 1 working · 2 ended today')
  expect(threadText(threads[1]!)).toBe('off goal · post draft · 1 idle')
  expect(threadsOf(GOALED, Array.from({ length: 9 }, (_, i) => member('p' + i, 'x'))).length).toBe(6)
})

test('the goal command sets, narrows, names a thread and removes', () => {
  const none = parseGoal('')
  expect(command(none, '', 'demo-app').next).toBe(undefined)
  const set = command(none, 'Ship the beta', 'demo-app').next!
  expect(set.projects).toEqual(['demo-app'])
  expect(command(set, 'Ship it', 'blog').next!.projects).toEqual(['demo-app'])
  expect(command(set, 'focus demo-app blog', 'x').next!.projects).toEqual(['demo-app', 'blog'])
  expect(command(set, 'focus all', 'x').next!.projects).toEqual([])
  expect(command(set, 'focus', 'x').next).toBe(undefined)
  const named = command(set, 'here the sign-up flow', 'demo-app').next!
  expect(named.lines['demo-app']).toBe('the sign-up flow')
  expect(command(named, 'here', 'demo-app').next!.lines['demo-app']).toBe(undefined)
  const gone = command(named, 'clear', 'x').next!
  expect([gone.goal, gone.lines['demo-app']]).toEqual(['', 'the sign-up flow'])
  expect(command(set, 'clear the backlog', 'x').next!.goal).toBe('clear the backlog')
})

test('a goal set by the command is written and stands first on the status line', async ($, on) => {
  engine(on, 0, CACHE)
  const written: any[] = []
  on('process.run', (_: any, e: any) => {
    if (e.argv.includes('goal.json')) written.push(JSON.parse(e.init.stdin))
    return { value: { exitCode: 0, stdout: '', stderr: '' } }
  })
  await start($)
  await $.command.run({ command: 'mtats', args: 'goal Ship the beta' } as any)
  expect(written.at(-1)).toEqual({ goal: 'Ship the beta', projects: ['website'], lines: {} })
  const ui = await $.ui.mount(line(STATUS))
  expect(await words(ui)).toContain('Ship the beta')
  await ui.unmount()
})

test('a folder is named as the app names it', () => {
  expect([folderOf('/h/code/demo-app/', '/h'), folderOf('/h', '/h'), folderOf('~'), folderOf(undefined)]).toEqual(['demo-app', '~', '~', '?'])
})
