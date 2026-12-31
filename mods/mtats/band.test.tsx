import { expect, mock, test } from 'claude-code/testing'

import SCENE from './fixtures/agents.cache'
import { canClose, noteFor, topLine } from './hooks/band'
import { pointsOf, scoreOf } from './hooks/score'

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

function engine(on: any, helpers: number, cache: string | null, list?: object[], notes?: object, days: Days = {}, at = NOW) {
  const clock = mock.clock(on, { now: at })
  own = ''
  const dayOf = (path: string) => days[/usage-(.*)\.jsonl$/.exec(path)?.[1] ?? '']
  on('fs.stat', (_: any, e: any) => {
    const text = dayOf(e.path)
    if (text === undefined) throw new Error('ENOENT')
    return { value: { kind: 'file', size: text.length, mtimeMs: 0, isLink: false } }
  })
  mock.env(on, { HOME: '/h' })
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('command.register', () => ({ value: { command: 'mtats' } }))
  on('session.id', () => ({ value: 'me' }))
  on('state.get', (_: any, e: any, next: any) => (e.key === 'mode' ? { value: { value: 'bypassPermissions', version: 1 } } : next(e)))
  on('fs.read', (_: any, e: any) => {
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

for (const width of [60, 100, 200]) {
  test(`draws at ${width} columns`, async ($, on) => {
    engine(on, 3, CACHE)
    await start($)
    const ui = await $.ui.mount(hint(width))
    const seen = await words(ui)
    expect(seen.includes('shift+tab')).toBe(false)
    expect(textOf(await ui.drawn())).toContain('This session · ● Keep open: 3 helpers at work')
    expect(textOf(await ui.drawn())).toContain('Other sessions · 1 needs you')
    expect(textOf(await ui.drawn())).toContain('1 quiet')
    expect(seen).toContain('Helper number 0')
    await ui.press({ key: 'others' })
    await ui.press({ key: 'quiet' })
    const open = await words(ui)
    expect(open).toContain('and 1 stopped')
    expect(open).toContain('Codex')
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

test('the general line: mode in red, the week by its pace', async ($, on) => {
  engine(on, 0, CACHE)
  await start($)
  for (const [week, left, tight] of [[84, '3h48m', false], [84, '2d0h', true], [49, '3d12h', false], [50, '3d12h', true],
    [10, '6d23h', false], [95, '3h00m', false], [100, '20m', true]] as const) {
    const ui = await $.ui.mount(line(STATUS.replace('week 82% resets 3d4h', `week ${week}% resets ${left}`)))
    const seen = await words(ui)
    expect(seen).toContain('bypass permissions')
    expect(seen).toContain(`week ${week}%`)
    expect(seen.split('"error"').length - 1).toBe(1)
    expect(seen.includes('"warning"')).toBe(tight)
    await ui.unmount()
  }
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
  expect(seen).toContain('and 8 more')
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
  expect(runs.length).toBe(2)
  const sent = JSON.stringify(runs[1])
  expect(sent).toContain('usage-1970-01-12.jsonl')
  expect(sent).toContain('cat >>')
  const line = JSON.parse(runs[1].init.stdin)
  expect(line).toEqual({ t: NOW / 1000, s: 'me', p: 'website', m: 'claude-sonnet-5-6', i: 1, o: 2, w: 3, h: 2, r: 4 })
})

test('the same cache as the panel: its groups, order and words, and the counts agree', async ($, on) => {
  engine(on, 0, JSON.stringify(SCENE))
  await start($)
  const ui = await $.ui.mount(hint(160))
  expect(textOf(await ui.drawn())).toContain('Other sessions · 1 needs you: tide, 6m · 1 working · 2 quiet')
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
  expect(seen.includes('Long done')).toBe(false)
})

test('red while something would stop, yellow while something is open, green only by a note', () => {
  const note = (state: string, words = '') => ({ state, words })
  const look = (...a: Parameters<typeof canClose>) => { const v = canClose(...a); return `${v.color} ${v.text}${v.why && ': ' + v.why}` }
  expect(look('busy', 0, 0, note('done'))).toBe('error Keep open: working')
  expect(look('busy', 1, 0, null)).toBe('error Keep open: 1 helper at work')
  expect(look('waiting', 0, 0, note('done'))).toBe('error Keep open: waiting for your answer')
  expect(look('idle', 0, 2, note('done'))).toBe('error Keep open: 2 background tasks running')
  expect(look('idle', 0, 0, note('watching', 'next 21:07'))).toBe('error Keep open: timer, next 21:07')
  expect(look('idle', 0, 0, note('waiting', 'a monitor'))).toBe('error Keep open: waiting for a monitor')
  expect(look('idle', 0, 0, note('open', 'your comments'))).toBe('warning Can be closed: still open: your comments')
  expect(look('idle', 0, 0, note('done'))).toBe('success Safe to close')
  expect(look('idle', 0, 0, note('checking'))).toBe('undefined Checking if it can be closed')
  expect(canClose('idle', 0, 0, null).color).toBe('warning')
  expect(canClose('idle', 0, 0, note('something new')).color).toBe('warning')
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
  expect(textOf(await ui.drawn())).toContain('This session · ● Safe to close · This work')
  expect(await words(ui)).toContain('"success"')
  await $.session.state({ status: 'busy' })
  expect(textOf(await ui.drawn())).toContain('● Keep open: working · This work')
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
  await clock.advance(10_000)
  expect(await scoreShown(ui)).toEqual({ score: 1_003_120, gain: '' })
  await clock.advance(15_000)
  expect(await scoreShown(ui)).toEqual({ score: 0, gain: '' })
  days[dayName(at + 86_400_000)] = turnLine('a', 40)
  await clock.advance(10_000)
  expect((await scoreShown(ui))!.score).toBe(40)
})

test('narrow widths drop the reset times, then on track, 5h, effort and the score, never context or week', () => {
  const shown = (width: number) => topLine(STATUS.split('\n')[0]!, 'bypassPermissions', width, 0, 1_234_567, 3_120).map(p => p.text).join('')
  expect(shown(200)).toContain('5h 20% resets 2h10m · week 82% · on track 55% · resets 3d4h · score 1,234,567 +3,120')
  expect(shown(112)).toBe('Opus 5.6 high · bypass permissions · context 33% · 5h 20% · week 82% · on track 55% · score 1,234,567 +3,120')
  expect(shown(96)).toBe('Opus 5.6 high · bypass permissions · context 33% · 5h 20% · week 82% · score 1,234,567 +3,120')
  expect(shown(78)).toBe('Opus 5.6 high · bypass permissions · context 33% · week 82% · score 1,234,567')
  expect(shown(72)).toBe('Opus 5.6 · bypass permissions · context 33% · week 82% · score 1,234,567')
  expect(shown(60)).toBe('Opus 5.6 high · bypass permissions · context 33% · week 82%')
})

test('on track: early and late in the week, no reset time, a reset that has passed, and the colour agrees', () => {
  const look = (week: string, left?: number) => {
    const parts = topLine(`context 1% | ${week}`, 'auto', 200, 0, undefined, 0, left)
    const used = parts.find(p => p.text.startsWith('week '))!
    return `${used.color ?? '-'} ${parts.map(p => p.text).join('').split('context 1% · ')[1]}`
  }
  expect(look('week 9% resets 6d19h')).toBe('- week 9% · on track 3% · resets 6d19h')
  // The first day counts as a whole one.
  expect(look('week 15% resets 6d19h')).toBe('warning week 15% · on track 3% · resets 6d19h')
  expect(look('week 90% resets 5h0m')).toBe('- week 90% · on track 97% · resets 5h0m')
  expect(look('week 98% resets 5h0m')).toBe('warning week 98% · on track 97% · resets 5h0m')
  expect(look('week 40%')).toBe('- week 40%')
  expect(look('week 40% resets 0m')).toBe('- week 40% · resets 0m')
  // The exact time left goes before the words.
  expect(look('week 50% resets 3d12h', 5040)).toBe('warning week 50% · on track 50% · resets 3d12h')
  expect(look('week 50% resets 3d12h', 5100)).toBe('warning week 50% · on track 49% · resets 3d12h')
  expect(look('week 50% resets 3d12h', 4900)).toBe('- week 50% · on track 51% · resets 3d12h')
})

test('the exact reset comes from the helper\'s file for this session, and a passed one is not used', async ($, on) => {
  const clock = engine(on, 0, null)
  own = JSON.stringify({ reading: { resetsAt: NOW / 1000 + 86_400 } })
  await start($)
  const ui = await $.ui.mount(line(STATUS, 200))
  expect(textOf(await ui.drawn())).toContain('on track 86%')
  own = JSON.stringify({ reading: { resetsAt: NOW / 1000 - 60 } })
  await clock.advance(5000)
  expect(textOf(await ui.drawn())).toContain('on track 55%')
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
