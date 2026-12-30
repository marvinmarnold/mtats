import { expect, mock, test } from 'claude-code/testing'

const band = (bodyColumns: number, extra: object = {}) => ({
  plugin: 'mtats',
  component: 'AbovePrompt' as const,
  surface: 'terminal' as const,
  props: {
    hasSurvey: false, isCollapsed: false, isFocused: false, isWorking: false, maxRows: 40,
    bodyColumns, scroll: { offset: 0, bodyRows: 39 }, view: {}, ...extra,
  },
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
  on('ui.render', { component: 'AbovePrompt' }, ($: any, e: any) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine</Text>
  })
  return clock
}

const start = ($: any) => $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
const words = async (ui: any) => JSON.stringify(await ui.drawn())

for (const width of [60, 100, 200]) {
  test(`draws at ${width} columns`, async ($, on) => {
    engine(on, 3, CACHE)
    await start($)
    const ui = await $.ui.mount(band(width))
    const seen = await words(ui)
    expect(seen).toContain('bypass permissions')
    expect(seen).toContain('This session · This work · 3 helpers')
    expect(seen).toContain('Other sessions · 2 · 1 needs you')
    expect(seen).toContain('Helper number 0')
    await ui.press({ key: 'others' })
    const open = await words(ui)
    expect(open).toContain('stopped')
    expect(open).toContain('Codex')
    await ui.unmount()
  })
}

test('no helpers, then eight', async ($, on) => {
  engine(on, 8, CACHE)
  await start($)
  const ui = await $.ui.mount(band(100))
  expect(await words(ui)).toContain('and 3 more')
  await ui.unmount()
})

test('no helpers and no cache', async ($, on) => {
  engine(on, 0, null)
  await start($)
  const ui = await $.ui.mount(band(100))
  const seen = await words(ui)
  expect(seen).toContain('This session')
  expect(seen.includes('Other sessions')).toBe(false)
  await ui.unmount()
})

test('a survey keeps the band', async ($, on) => {
  engine(on, 1, CACHE)
  await start($)
  const ui = await $.ui.mount(band(100, { hasSurvey: true }))
  expect(await words(ui)).toContain('engine')
  await ui.unmount()
})

const hint = { plugin: 'mtats', component: 'PromptHint' as const, surface: 'terminal' as const,
  props: { isDraft: false, isWorking: false, hint: '3 background tasks · esc to interrupt · ← 5 agents' } }
const line = { plugin: 'mtats', component: 'StatusLine' as const, surface: 'terminal' as const,
  props: { text: STATUS, isManaged: false, isWorking: false, maxRows: 5, columns: 100 } }

for (const isCollapsed of [false, true]) {
  test(`the footer is trimmed only while the band shows (collapsed ${isCollapsed})`, async ($, on) => {
    const clock = engine(on, 1, CACHE)
    await start($)
    const status = await $.ui.mount(line)
    const ui = await $.ui.mount(band(120, { isCollapsed }))
    await clock.advance(5000)
    const under = await $.ui.mount(hint)
    await clock.advance(5000)
    expect((await words(ui)).includes('2 tasks')).toBe(true)
    expect((await words(under)).includes('background')).toBe(isCollapsed)
    expect((await words(status)).includes('context 33%')).toBe(isCollapsed)
    expect(await words(ui)).toContain('week 82%')
  })
}
