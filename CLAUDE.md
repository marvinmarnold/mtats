# mtats

A small system monitor for the Mac's menu bar. Swift, AppKit and SwiftUI, one dependency (Sparkle). Terms: `CONTEXT.md`. Decisions: `docs/adr/`. Plan: `docs/plans/`. This repo is public.

## Build, test, run
- The gate, all green before a pull request (the CI job `build-test` runs the same steps, then the macOS half of the release rehearsal):
  ```
  swift build --build-system swiftbuild
  Scripts/swift-test.sh
  Scripts/tests/run.sh
  Scripts/package-app.sh -c release && Scripts/check-bundle.sh .build/mtats.app --release --signed --sparkle
  Scripts/smoke-test.sh
  ```
- Site: `site/` is Astro on Firebase Hosting and deploys from `main` when `site/**` changes, and with every release. Build it with `cd site && npm ci && MTATS_SITE_BOOTSTRAP=1 npm run build`. Without the variable the build stops unless `Scripts/site-data.sh site` has fetched the published data, and that script overwrites the two committed feeds under `site/public/`.
- Start the app with `open` or from Finder, never by running `Contents/MacOS/mtats` from a shell: macOS can file an app under the program that first started it and then hide its menu bar items. The smoke test is the one exception, until it runs a copy whose bundle identifier ends in `.smoke`.
- Start a release build with update checks off: `open -n .build/mtats.app --args -SUEnableAutomaticChecks '<false/>'`. The one exception is the house install, the copy in `/Applications` on the build machine. It is the proof copy for updates: it takes every release candidate by itself and is never replaced by hand.
- Quit only the copy you started, by its pid. On the build machine never run `pkill mtats`, `killall mtats` or `Scripts/dev.sh` (it runs `pkill -x mtats`, which would also quit the house install).
- The build machine is shared. A build, a test run or the gate is a heavy job: take the machine lock first and drop it right after (the lock's path is in the project memory).

## Product code and its budget
Product code is `Sources/**/*.swift`, `Plugins/**/*.swift`, `Package.swift` and the four `Plugins/*/Info.plist`: 2,069 lines when the revival began. Ceilings: 1,900 at 0.2.0, 1,600 at 0.3.0, 2,100 at 1.0. A feature pull request states the lines it adds. The four built-in widgets stay bundles (ADR-0001).

## Releases
- Tag-only. Pushing `vX.Y.Z` or `vX.Y.Z-rc.N` runs `release.yml`: build, sign, notarise, feed, publish. `Releases/<version>.md` must be on `main` first. Run `Scripts/release-preflight.sh <version>` before tagging.
- A release candidate first, and one change to release behaviour per candidate. A change to what a tag run does, including an action version bump in `release.yml`, is such a change: it waits for a candidate with no other such change, or takes its own.
- Never move or delete a `v*` tag. A failed candidate takes the next rc number; a failed stable release takes the next patch number. A run that failed for a cause outside the repo is re-run on the same tag and is not a failed candidate.
- A stable release is cut from the newest candidate, one that an installed copy took: the stable tag sits on a later commit and differs from that candidate only by notes under `Releases/` (`git diff --quiet <rc> <stable> -- . ':(exclude)Releases'`; the preflight and the tag run both check it with `Scripts/stable-guard.sh`). Anything else that merges after a candidate means a new candidate comes first. At most one stable release a day.
- Until one feed serves both channels (0.1.5), the house install is on the beta feed: its beta setting is removed to take a stable release and put back before the next candidate.
- After every candidate, check the live feed and see one real update arrive on the house install.
- The minimum macOS is 26.0, and every place that states it must say the same. Old notes under `Releases/` keep what they said.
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
Disk, battery or sensor widgets. Alerts. Analytics or any identifier in the app. Reading tokens, cookies, the Keychain or transcripts. Detecting whether macOS hides the menu bar items: the auto-collapse code that does it today is deleted in 0.3.0, and the app will ask the person instead. `MenuBarExtra`. An Xcode project. Swift 6 language mode before 1.0.
