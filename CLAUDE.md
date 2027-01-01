# mtats

A small system monitor for the Mac's menu bar. Swift, AppKit and SwiftUI, one dependency (Sparkle). Terms: `CONTEXT.md`. Decisions: `docs/adr/`. Plan: `docs/plans/`. This repo is public.

## Build, test, run
- The gate: `make gate`, green before a pull request. It checks the line ceiling, builds and runs the unit tests, makes one release package and checks it and its DMG, runs the smoke test on a copy of that package, runs shellcheck over the shell scripts (`Scripts/check-shell.sh`, which pins its version), and runs the shell tests. The CI job `build-test` (which then runs the macOS half of the release rehearsal), the release run and the preflight all call it; a new check goes into one of its steps, never into a caller, except one that must not be able to stop a release, which is a step of `ci.yml` alone. The shell tests run side by side; one that reads the version or a tag is also listed in `Scripts/tests/run.sh`, as the rehearsal runs only those again. For a docs-only change `Scripts/tests/run.sh` is enough: it builds nothing and starts no app.
- The probe (`hosted-look.yml`: `probe-build`, `probe-macos-15`, `probe-macos-26`, `probe-macos-27`) measures every pull request on three hosted macOS versions and fails above the ceiling in `docs/budgets.md`; a change that costs wakeups names its budget row. It is not part of the gate, and not a required check.
- Site: `site/` is Astro on Firebase Hosting and deploys from `main` when `site/**` changes, and with every release. Build it with `cd site && npm ci && MTATS_SITE_BOOTSTRAP=1 npm run build`. Without the variable the build stops unless `Scripts/site-data.sh site` has fetched the published data, and that script overwrites the two committed feeds under `site/public/`.
- Start the app with `open` or from Finder, never by running `Contents/MacOS/mtats` from a shell: macOS can file an app under the program that first started it and then hide its menu bar items. No script runs the binary of a bundle with the production identifier: the smoke test runs a re-signed copy whose identifier ends in `.smoke`, made by `Scripts/smoke-copy.sh`, and the app refuses the smoke flag under any other identifier.
- Start a release build with update checks off: `open -n .build/mtats.app --args -SUEnableAutomaticChecks '<false/>'`. The one exception is the house install, the copy in `/Applications` on the build machine. It is the proof copy for updates: it takes every release candidate by itself and is never replaced by hand. Two exceptions. A candidate that changes the toolchain or the SDK stamp is held back from it: its beta setting goes off before the tag and on again once the hosted look on macOS 26 has passed. A copy that no longer starts is installed again by hand, which proves no update.
- The house install is left running on the build machine, so that it checks for updates once a day like any installed copy. After a restart of the machine start it again with `open -a /Applications/mtats.app`.
- Quit only the copy you started, by its pid. On the build machine never run `pkill mtats` or `killall mtats`, which would also quit the house install, or `Scripts/dev.sh`, whose build shares the house install's preferences.
- The build machine is shared. A build, a test run or the gate is a heavy job: take the machine lock first and drop it right after (the lock's path is in the project memory).

## Toolchain
CI and releases run on the hosted `xcode-27` image (macOS 27) with the Xcode that `ci.yml` and `release.yml` name by path; no unit test runs on macOS 26 there. The floor of what ships is 15.0 (`Scripts/min-macos.txt`) and its SDK stamp 26.0 (`Scripts/sdk-stamp.txt`, set by `Scripts/stamp-sdk.sh` before signing). `check-bundle.sh --release` also pins the linker (`Scripts/linker-version.txt`), so the gate needs that Xcode, and a later one moves both paths, the one in `hosted-look.yml` and the constant together, in a candidate of its own.

## Product code and its budget
Product code is `Sources/**/*.swift`, `Plugins/**/*.swift`, `Package.swift` and the `Plugins/*/Info.plist`: 2,069 lines when the revival began. The built-in widgets stay bundles (ADR-0001). The agents plugin (`Sources/AgentsCore`, `Plugins/AgentsWidget`) is counted apart, against `Scripts/line-ceiling-agents.txt`.
- `Scripts/line-ceiling.txt` holds the ceiling and the gate checks it (`Scripts/check-lines.sh`). A pull request that needs room raises the number in the same pull request by exactly its net lines and says so in its body: `Line ceiling: <old> -> <new> (+<n>): <what for>`. A pull request that removes code may lower the number, never below the count.
- The stable releases 0.2.0, 0.3.0 and 1.0 must be within their rung: 1,900, 1,608 and 3,500 lines. (1.0 was 2,100 until 2026-12-28, when the owner asked for the basics of the well known monitors: graphs, disk, battery, busiest apps and agents that open on a click.) The preflight refuses a stable version above its rung and prints how far a candidate is from it. The pull request that first gets under a rung lowers the number to it.

## Releases
- Tag-only. Pushing `vX.Y.Z` or `vX.Y.Z-rc.N` runs `release.yml`: build, sign, notarise, feed, publish. `Releases/<version>.md` must be on `main` first. Run `Scripts/release-preflight.sh <version>` before tagging.
- A release candidate first, and one change to release behaviour per candidate. A change to what a tag run does, including an action version bump in `release.yml`, is such a change: it waits for a candidate with no other such change, or takes its own.
- Never move or delete a `v*` tag. A failed candidate takes the next rc number; a failed stable release takes the next patch number. A run that failed for a cause outside the repo is re-run on the same tag and is not a failed candidate.
- A stable release is cut from the newest candidate, one that an installed copy took: the stable tag sits on a later commit and differs from that candidate only by notes under `Releases/` (`git diff --quiet <rc> <stable> -- . ':(exclude)Releases'`; the preflight and the tag run both check it with `Scripts/stable-guard.sh`). Anything else that merges after a candidate means a new candidate comes first. At most one stable release a day.
- There is one feed, `/appcast.xml`. A candidate's item carries the `beta` channel tag and a stable item carries none; `Scripts/check-feed.sh` fails the release otherwise.
- `/beta/appcast.xml` is the feed of installs from before update channels. Its last writer is the version in `MTATS_LAST_OLD_BETA_VERSION` (`Scripts/release-env.sh`), and it is never written again. No other candidate is released before that version is in `/beta/appcast.xml`.
- Never re-run a release older than the newest one: a tag from before the publish job checked this carries its own workflow, and no code can protect the feeds from it.
- The house install keeps "Receive beta updates" ticked and takes stable releases with it ticked.
- After every candidate, check the live feed and see one real update arrive on the house install.
- The minimum macOS is 15.0, and every place that states it must say the same. Old notes under `Releases/` keep what they said.
- Copy on the site about what the app does changes after the stable release that makes it true.
- Every pull request rehearses `release.yml` without a tag or a secret: `Scripts/rehearse-release.sh`, which also runs on a Mac, in a throwaway clone. It runs the steps' own text; a step you add or rename must be added to its `plan`.
- The CI job names `build-test` and `release-rehearsal` are an interface: they are the required checks on `main`. Rename them only together with the ruleset.

## Secrets
Secrets: 1Password Agent vault. Never print or commit a value.
- "mtats Sparkle EdDSA private key" (document): signs the update feed.
- "mtats notary key (App Store Connect .p8)" (document): notarisation. Its key id and issuer id are variables of the GitHub `release` environment.
- Other release credentials, and where copies are kept: the project memory, not this public repo.

CI signs from the secrets of the `release` environment, so no release depends on one machine.

## A public repo
- Nothing private in a commit, pull request, issue or CI log: no install counts, ad plans, spend or contact details. Those live in the private marketing hub (its location is in the global rules; its own rules are in `rules/MARKETING.md` there).
- What the site and the README may say: `docs/CHARTER.md` (the rules) and `docs/claims.json` (what has shipped). After a change to the README or `site/`, run `(cd site && npm ci && MTATS_SITE_BOOTSTRAP=1 npm run build && npm test) && node site/scripts/lint-claims.mjs`; build first, as the check reads whatever is in `site/dist`. It is a CI step on purpose, not a part of the gate, so that it can never stop a release.
- Handoff files are local: `docs/HANDOFF-*.md` is ignored by git and never committed.
- A Dependabot pull request is a notice, never merged as it is: redo its change on a branch of your own (`git cherry-pick -n` its commit, then commit), open your own pull request and close the bot's.
- Commits are authored by the repository owner alone: no `Co-Authored-By` and no line crediting an agent or a tool. Old commits keep the lines they have; history is not rewritten.

## Not building
Sensor widgets or fan control. Alerts. Analytics or any identifier in the app. Reading tokens, cookies, the Keychain or transcripts. Detecting whether macOS hides the menu bar items: the auto-collapse code that did it was deleted in 0.3.0 (ADR-0007), and the app asks the person instead. `MenuBarExtra`. An Xcode project. Swift 6 language mode before 1.0.
