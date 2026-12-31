import { expect, mock, test } from 'claude-code/testing'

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

function engine(on: any, helpers: number, cache: string | null) {
  const clock = mock.clock(on, { now: NOW })
  mock.env(on, { HOME: '/h' })
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('command.register', () => ({ value: { command: 'mtats' } }))
  on('session.id', () => ({ value: 'me' }))
  on('state.get', (_: any, e: any, next: any) => (e.key === 'mode' ? { value: { value: 'bypassPermissions', version: 1 } } : next(e)))
  on('fs.read', (_: any, e: any) => {
    if (cache && e.path.endsWith('agents.cache')) return { value: cache }
    return { value: '' }
  })
  on('agent.list', () => ({
    value: Array.from({ length: helpers }, (_, i) => ({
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

for (const width of [60, 100, 200]) {
  test(`draws at ${width} columns`, async ($, on) => {
    engine(on, 3, CACHE)
    await start($)
    const ui = await $.ui.mount(hint(width))
    const seen = await words(ui)
    expect(seen.includes('shift+tab')).toBe(false)
    expect(seen).toContain('This session · This work · 3 helpers')
    expect(seen).toContain('Other sessions · 2')
    expect(seen).toContain('1 needs you')
    expect(seen).toContain('Helper number 0')
    await ui.press({ key: 'others' })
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
  expect(await words(ui)).toContain('120k')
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
