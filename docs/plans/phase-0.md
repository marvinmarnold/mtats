# Phase 0: safe and true

Reviewed 2026-12-25: two independent passes, no open findings.

One release, 0.1.4, that is true about what it needs and proves the release pipeline still works after seven idle weeks. If the pipeline cannot deliver it, the revival stops here.

## Why
- In every build inspected (0.1.0-rc.3 to 0.1.3) the app and its four widgets are stamped `minos 26.0` (the plugin library they share, in 0.1.3, says 14.0), while `Package.swift`, the Info.plist template, both update feeds and the site say macOS 14. The cause is two bare `swiftc` calls with no `-target` (`Scripts/package-app.sh`, `Scripts/build-plugin.sh`).
- 3 of the 11 release runs failed, and one `v*` tag was moved by hand. The gate exists in several copies, and three CI settings live in repository variables where a pull request cannot see or change them.
- The repo has no README and no CLAUDE.md, so neither a person nor an agent can tell how it is built, started or released.

## Terms
- Product code: `Sources/**/*.swift`, `Plugins/**/*.swift`, `Package.swift` and the four `Plugins/*/Info.plist`. It is 2,069 lines today, and the ceiling starts there.
- The proof copy: one installed copy of the app on the build machine that is left to update itself. It is on the beta feed and set to install updates with no click.
- A candidate: a release tagged `vX.Y.Z-rc.N`, published to the beta feed.

## Work, in order
Build lane: one pull request at a time, each through the local gate, one independent review of the diff, CI and a check against this page.

1. **Rules and clean-up.** `CLAUDE.md` (the rules below, how to start the app, where secrets are kept, the names of the required CI checks as an interface). `.gitignore` gains `.claude/`, `.superpowers/` and `docs/HANDOFF-*.md`. The two old plans under `docs/superpowers/plans/` (4,213 lines), `Scripts/verify.sh` and `Scripts/pin-actions.sh` are deleted; `Scripts/fetch-sparkle-tools.sh` stays because the release workflow calls it. The site lockfile is marked generated. A README skeleton that says macOS 26.
2. **Release rehearsal.** Every pull request goes through the release steps that need no secret, under the conditions of a tag run, for a candidate and for a stable version: the gate, the package, the update guard, the DMG, the feed, the site build and the upload as a dry run. It signs the feed with a throwaway key made in the job and reads no secret, so it also runs on fork and Dependabot pull requests, and it is part of the required checks. The runner label, the Xcode path and the smoke command move from repository variables into the workflow files. The release workflow gains one guard, for stable tags only: the stable tag's commit is later than its newest candidate and differs from it only under `Releases/`. The guard is proved by shell tests with pass and fail cases, and the rehearsal runs it on a candidate and stable pair made inside the job. Dependabot for actions and npm arrives here, when CI can judge its pull requests.
3. **The floor.** One `MIN_MACOS` value. `-target arm64-apple-macosx26.0` on both `swiftc` calls. A `vtool` assertion in `Scripts/check-bundle.sh`, with a shell test that feeds it a wrong floor. 26.0 in the live places: `Package.swift`, the Info.plist template, `release.yml`, the home page (the text and its fallback value), `latest.example.json`, `test-render-info-plist.sh`. Old notes under `Releases/` keep 14. Then `v0.1.4-rc.1`. When the proof copy has taken it with no click, `v0.1.4`; the proof copy's beta setting is removed so that it takes the stable release, and put back before the next candidate.
4. **One gate.** `make gate` replaces the remaining copies of the gate and prints its wall time. The smoke test runs a re-signed copy whose bundle identifier ends in `.smoke`, loads only the four built-in widgets, and neither it nor the unit tests leave preference files behind. The line ceiling is checked: it rises only when a pull request says by how much. Then `v0.1.5-rc.1` from that commit.
5. **The probe in CI.** Interrupt wakeups a second, measured on every pull request against `docs/budgets.md`: the ceiling is 15 until phase 2 has merged, then 1.3 times the figure measured on that build. One workflow builds once on the hosted macOS 27 image with the 26.0 target, and two launch jobs start that build on the hosted macOS 26 and macOS 27 images. The probe also fails under 80% of the expected ticks, on any open socket, or when the loaded widgets are not exactly the four built-ins. This item needs the hosted look's workflow and scripts merged first, and it does not hold up phase 1's channels work.

Beside the lane:
- **Keys and the required check.** Done 2026-12-25: release keys are backed up in the vault, and `build-test` is a required check on `main`. CI signs from its own copies, so no release depends on one machine.
- **Spikes.** Seven short experiments, no pull request, one at a time on the build machine: the shared kit as a SwiftPM dynamic library with the hand relink removed; a plain value made in a bundle and read in the host; channel tags and Markdown notes from the feed tool; plain `swift test`; the size of the target design's four core files; memory with Settings open and after it closes; a no-click update of the proof copy on its old build. They decide details of later pull requests, not their order.
- **A look on hosted macOS 26 and 27.** A pull request adds a manual CI job that starts the notarised 0.1.3 with `open` on both images, with public IP lookup and update checks off, and records: drawn or not, in normal and compact layout; which panel each click opens; the menu bar host's log lines for the app; and 60 s of cost for the app and the system's own menu bar processes, with the app off, normal and compact. The results are summarised in that pull request; the raw files are the job's artifacts.
- **Request logs.** One privacy sentence on the site, in a site-only pull request. Then the web host's request logging is switched on. Nothing is added to the app.

Order between the two: the request logs are on and the no-click spike has run before `v0.1.4-rc.1` is tagged.

## Rules, from this phase on
- A candidate first, and one change to release behaviour per candidate. The rehearsal changes nothing a candidate does: three settings keep their values, and the guard does nothing for a candidate. The floor is the one change in `v0.1.4-rc.1`. An action version bump that touches `release.yml` is such a change: it waits for a candidate with no other such change, or takes its own.
- A `v*` tag is never moved or deleted. A failed candidate takes the next rc number; a failed stable release takes the next patch number, and the version names in this page shift with it. A run that failed for a cause outside the repo is re-run on the same tag and is not a failed candidate.
- A stable release is cut from the newest candidate, one that an installed copy took: the stable tag sits on a later commit and differs from that candidate only by notes under `Releases/`. Anything else that merges after a candidate means a new candidate comes first. At most one stable release a day.
- The app is started with `open` or from Finder, never by running its binary from a shell: macOS can file an app under the program that first started it and then hide its menu bar items. Release builds started by automation pass `-SUEnableAutomaticChecks '<false/>'`, except the one proof copy.
- Copy about what the app does changes on the site after the stable release that makes it true, not before.

## Done when
- Clean-up: the repo's README call returns 200, and `git check-ignore docs/HANDOFF-x.md` matches.
- Rehearsal: a pull request that breaks the feed step fails a required check; no workflow reads `vars.MTATS_*`.
- Floor: `vtool -show-build` prints `minos 26.0` for the host, the kit and the four widgets inside the published 0.1.4 DMG; a shell test proves `check-bundle.sh` fails a wrong floor; the newest item of `/appcast.xml`, `/latest.json` and the home page say macOS 26.
- Proof: the proof copy moved to 0.1.4-rc.1 and then to stable 0.1.4, each with no click, and the request log shows its update checks.
- One gate: a pull request that adds 300 lines of product code fails the gate; no script executes the production app's binary directly; `make gate` runs in under 180 s on the build machine; `v0.1.5-rc.1` publishes green.
- Probe: a recorded reading at 20 wakeups a second fails the checker; both launch jobs are green.
- Spikes: one results file with seven verdicts.
- Hosted look: results for both images.
- Request logs: the live page shows the sentence; three marker requests are in the log, `/` as 200, `/download` as 302 and `/appcast.xml` as 200. If redirects are not logged, the download store's own usage logs are switched on after the site sentence names them.

## If it goes wrong
- A release run fails: fix the tooling and take the next rc number. After a failed stable tag, that is the first candidate of the next patch number.
- The no-click spike on the old build fails: that update is clicked through once by screen control and does not count as proof. If 0.1.4-rc.1 itself does not arrive on the proof copy with no click, `v0.1.4` is not tagged: the cause is fixed and the next candidate is taken. If the cause sits in the build the proof copy is running, the copy is clicked forward once to a build with the fix; that step proves nothing and does not count toward the three below.
- Three candidates in a row that fail to publish or to arrive with no click: the pipeline is not revived. Stop and write down why.
- The build machine is busy (the gate runs over 180 s, or a build waits more than ten minutes for its turn): the gate runs in CI only for that pull request.

## Not in this phase
Update channels in one feed (phase 1). Any change to what the app shows or how it samples (phase 2). The macOS 27 SDK for releases (phase 3).
