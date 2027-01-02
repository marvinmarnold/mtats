# mtats

A small system monitor for the Mac's menu bar, for macOS 15.0 and later (`Scripts/min-macos.txt`). Swift, AppKit and SwiftUI, one dependency (Sparkle). This repo is public.

## Layout
`Sources/` app and libraries. `Plugins/` the built-in widgets, which stay bundles (ADR-0001). `Tools/mtats-agent` helper. `mods/mtats` Claude Code mod. `Tests/`. `Scripts/` build, gate, release. `site/` web site. `Releases/` notes per version. `docs/` rules, decisions, plans.

## Commands
- `make gate`: line ceiling, unit tests, one release package and its DMG checked, smoke test on a copy, shellcheck (`Scripts/check-shell.sh`, which pins its version), shell tests. CI (`build-test`), the release run and the preflight call it. A new check goes into one of its steps, never into a caller; a check that must not be able to stop a release is a step of `ci.yml` alone.
- `Scripts/tests/run.sh`: the shell tests alone. Builds nothing, starts no app. They run side by side; one that reads the version or a tag is also listed in that script, as the rehearsal runs only those again.
- After a change to the README or `site/`: `(cd site && npm ci && MTATS_SITE_BOOTSTRAP=1 npm run build && npm test) && node site/scripts/lint-claims.mjs`. Build first: the check reads `site/dist`. It is a CI step, not part of the gate, so that it can never stop a release.

## Hard rules
**Tests**
- On the maintainer's shared build Mac, while working: no full build, test suite, gate, look or timing check. At most one incremental `swift build` of the changed target, at the end of a piece of work. The gate and required checks run on GitHub: start or re-run none by hand.
- One test on a real Mac per pull request, on the final commit, after review, just before the merge (job `mtats-merge-<PR>`). If it fails, fix and re-run what failed, or all of it if the fix touched other parts. The build Mac is shared: this test, the release preflight (it runs the gate) and any other heavy job wait their turn in its job queue (how: the maintainer's global rules).
- Timing measurements that need the Mac to itself (`mtats-measure-<job>`): only for a release that claims a number.
- Elsewhere: `make gate` is green before a pull request. For a docs-only change `Scripts/tests/run.sh` is enough, on any machine.

**Running the app**
- Start it with `open` or from Finder, never by running `Contents/MacOS/mtats` from a shell: macOS can then hide its menu bar items. No script runs the binary of a bundle with the production identifier (the smoke test uses a `.smoke` copy from `Scripts/smoke-copy.sh`; the app refuses the smoke flag under any other identifier).
- Start a release build with update checks off: `open -n .build/mtats.app --args -SUEnableAutomaticChecks '<false/>'`. The one exception is the house install (`/Applications/mtats.app` on the build Mac). It is the proof copy for updates: never replace, reinstall or copy a build over it by hand (`docs/releasing.md`).
- Quit only the copy you started, by its pid. On the build Mac never `pkill mtats`, `killall mtats` or `Scripts/dev.sh`: they hit the house install or share its preferences.

**Releases**
- Never move or delete a `v*` tag. Never re-run a `release` run older than the newest release. Before any tag or re-run read `docs/releasing.md`.

**Line ceiling**
- Product code is `Sources/**/*.swift`, `Plugins/**/*.swift`, `Package.swift` and `Plugins/*/Info.plist` (2,069 lines when the revival began). The agents plugin (`Sources/AgentsCore`, `Plugins/AgentsWidget`) is counted apart, against `Scripts/line-ceiling-agents.txt`, and Checkup (`Sources/CheckupCore`, `Plugins/CheckupWidget`) against `Scripts/line-ceiling-checkup.txt`. The helper (`Tools`) and the mod (`mods`, without tests) have `Scripts/line-ceiling-helper.txt` and `Scripts/line-ceiling-mod.txt`.
- The gate checks `Scripts/line-ceiling.txt`. A pull request that needs room raises it by exactly its net lines and says in its body: `Line ceiling: <old> -> <new> (+<n>): <what for>`. One that removes code may lower it, never below the count.
- Stable 0.2.0, 0.3.0, every later 0.x and 1.0 must be within their rung: 1,900, 1,608, 3,715 and 3,500 lines. The pull request that first gets under a rung lowers the ceiling to it.

**Public repo**
- Nothing private in a commit, pull request, issue or CI log: no install counts, ad plans, spend or contact details. They live in the private marketing hub (see its `rules/MARKETING.md`).
- Handoff files `docs/HANDOFF-*.md` are git-ignored; never commit one.
- Commits are authored by the repository owner alone: no `Co-Authored-By` and no line crediting an agent or a tool. Old commits stay as they are; history is not rewritten.
- A Dependabot pull request is a notice, never merged: `git cherry-pick -n` its commit onto your own branch, commit, open your own pull request and close the bot's.

**Not building**
Sensor widgets or fan control. Alerts. Analytics or any identifier in the app. Reading tokens, cookies, the Keychain or transcripts. Detecting whether macOS hides the menu bar items (ADR-0007: the app asks the person). `MenuBarExtra`. An Xcode project. Swift 6 language mode before 1.0.

## Secrets
1Password Agent vault. Never print or commit a value.
- "mtats Sparkle EdDSA private key" (document): signs the update feed.
- "mtats notary key (App Store Connect .p8)" (document): notarisation. Its key id and issuer id are variables of the GitHub `release` environment.
- Other release credentials, and where copies are kept: the project memory, not this repo.

## Before you touch X, read Y
| X | Y |
|---|---|
| Releases, tags, `release.yml` (also a Dependabot bump), feeds, the house install, toolchain, minimum macOS, CI job names | `docs/releasing.md` |
| Terms | `CONTEXT.md` |
| A feature, or how something should look or behave | `docs/DIRECTION.md` (what the owner wants; update it with the change) |
| Plugin seam, panel, menu bar items, threads | `docs/adr/` |
| Wakeups, CPU, memory, timers, helper processes (a change that costs wakeups names its budget row; the `hosted-look.yml` probe is not in the gate and not a required check) | `docs/budgets.md` |
| Building or deploying `site/` | `docs/releasing.md`, "Site" |
| README, site copy, release notes, any public wording | `docs/CHARTER.md` (rules), `docs/claims.json` (what has shipped) |
