// SPDX-License-Identifier: MIT
// A session keeps the mod it loaded, so the lines say when a newer one is on disk. Two files are looked at: this
// mod's own manifest, which is the installed one where the mod is read from its folder, and for a marketplace
// install, which keeps each version in a folder of its own, Claude Code's list of installed plugins.
import type { EngineInterface } from 'claude-code'

// The same as in plugin.json; Scripts/tests/test-mods.sh checks it. A constant, as the manifest changes under us.
export const VERSION = '0.14.10'

const numbers = (v: unknown) => (typeof v === 'string' && /^\d+\.\d+\.\d+$/.test(v) ? v.split('.').map(Number) : undefined)
export const isNewer = (a: unknown, b: unknown) => {
  const x = numbers(a)
  const y = numbers(b)
  if (!x || !y) return false
  const at = x.findIndex((n, i) => n !== y[i])
  return at >= 0 && x[at]! > y[at]!
}

async function json($: EngineInterface, path: string): Promise<any> {
  try {
    return JSON.parse(await $.fs.read(path))
  } catch {} // no file, or not one we can read: nothing to say
}

/** The highest installed version above the running one, if there is one. */
export async function newerThanRunning($: EngineInterface, cwd: string): Promise<string | undefined> {
  const root = $.plugin.root
  const found: unknown[] = [(await json($, `${root}/.claude-plugin/plugin.json`))?.version]
  const [, plugins, market, name] = /^(.*)\/cache\/([^/]+)\/([^/]+)\/[^/]+\/?$/.exec(root) ?? []
  if (plugins) {
    const list = (await json($, `${plugins}/installed_plugins.json`))?.plugins?.[`${name}@${market}`]
    // An install for another project's sessions is not one a reload here would take.
    for (const entry of Array.isArray(list) ? list : []) {
      if (!entry?.projectPath || `${cwd}/`.startsWith(`${entry.projectPath}/`)) found.push(entry?.version)
    }
  }
  return found.reduce<string | undefined>((best, v) => (isNewer(v, best ?? VERSION) ? (v as string) : best), undefined)
}
