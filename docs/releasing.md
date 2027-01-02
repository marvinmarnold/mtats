# Releasing mtats

## Cutting a release
- Tag-only. Pushing `vX.Y.Z` or `vX.Y.Z-rc.N` runs [`release.yml`](../.github/workflows/release.yml): build, sign, notarise, feed, publish. `Releases/<version>.md` must be on `main` first. Run `Scripts/release-preflight.sh <version>` before tagging.
- Before tagging, on a Mac: `Scripts/check-panel-memory.sh <packaged mtats.app>` (row 21 of [`budgets.md`](budgets.md)); it shows the panel 6 times.
- A release candidate first, and one change to release behaviour per candidate. A change to what a tag run does, including an action version bump in `release.yml`, is such a change: it waits for a candidate with no other such change, or takes its own.
- Never move or delete a `v*` tag. A failed candidate takes the next rc number; a failed stable release takes the next patch number. A run that failed for a cause outside the repo is re-run on the same tag and is not a failed candidate.
- A stable release is cut from the newest candidate, one that an installed copy took: the stable tag sits on a later commit and differs from that candidate only by notes under `Releases/` (`git diff --quiet <rc> <stable> -- . ':(exclude)Releases'`; the preflight and the tag run both check it with `Scripts/stable-guard.sh`). Anything else that merges after a candidate means a new candidate comes first. At most one stable release a day.
- A stable release must be within its line rung (`CLAUDE.md`, "Line ceiling"). The preflight refuses one above it and prints how far a candidate is from it.
- Never re-run a release older than the newest one: a tag from before the publish job checked this carries its own workflow, and no code can protect the feeds from it.
- Site copy about what the app does changes after the stable release that makes it true ([`CHARTER.md`](CHARTER.md#when-copy-changes)).

## Feeds
- There is one feed, `/appcast.xml`. A candidate's item carries the `beta` channel tag and a stable item carries none; `Scripts/check-feed.sh` fails the release otherwise.
- `/beta/appcast.xml` is the feed of installs from before update channels. Its last writer was 0.1.5-rc.2, and it is never written again: `Scripts/publish.sh` refuses a release that has one. The site goes on serving the published file.

## Site
- `site/` is Astro on Firebase Hosting. It deploys from `main` when `site/**` changes, and with every release.
- Build it with `cd site && npm ci && MTATS_SITE_BOOTSTRAP=1 npm run build`. Without the variable the build stops unless `Scripts/site-data.sh site` has fetched the published data, and that script overwrites the two committed feeds under `site/public/`.

## Signing
CI signs from the secrets of the GitHub `release` environment, so no release depends on one machine. The vault items behind the Sparkle and notary keys are in `CLAUDE.md`, "Secrets".

## The house install
The copy in `/Applications` on the build machine is the proof copy for updates.
- It takes every release candidate by itself and is never replaced by hand. It keeps "Receive beta updates" ticked and takes stable releases with it ticked.
- It runs with update checks on and is left running, so that it checks once a day like any installed copy. After a restart of the machine start it with `open -a /Applications/mtats.app`.
- A candidate that changes the toolchain or the SDK stamp is held back from it: its beta setting goes off before the tag and on again once the hosted look on macOS 26 has passed.
- A copy that no longer starts is installed again by hand, which proves no update.
- After every candidate, check the live feed and see one real update arrive on it.

## Rehearsal and required checks
- Every pull request rehearses `release.yml` without a tag or a secret: `Scripts/rehearse-release.sh`, which also runs on a Mac, in a throwaway clone. It runs the steps' own text; a step you add or rename must be added to its `plan`.
- The CI job names `build-test` and `release-rehearsal` are an interface: they are the required checks on `main`. Rename them only together with the ruleset. `build-test` runs `make gate`, then the macOS half of the rehearsal.
- The probe (`hosted-look.yml`: `probe-build`, `probe-macos-15`, `probe-macos-26`, `probe-macos-27`) measures every pull request on three hosted macOS versions and fails above the ceiling in [`budgets.md`](budgets.md). It is not part of the gate, and not a required check.
- A tag also starts `release-first.yml`, which cancels the pull requests' optional runs (`hosted-look`, `compare-look`, `compare-helper`) to free the Macs; re-run them after the release, its summary has the commands. Before you re-run a release, start it by hand: `gh workflow run release-first.yml`. A release can still wait for a Mac with nothing else running; GitHub drops it after 15 minutes or more ("not acquired by Runner"), and then re-run its failed job.

## Toolchain and minimum macOS
- CI and releases run on the hosted `xcode-27` image (macOS 27) with the Xcode that `ci.yml` and `release.yml` name by path; no unit test runs on macOS 26 there.
- What ships is universal, arm64 and x86_64 (ADR-0011).
- The floor of what ships is 15.0 (`Scripts/min-macos.txt`), and every place that states it must say the same. Old notes under `Releases/` keep what they said.
- The SDK stamp is 26.0 (`Scripts/sdk-stamp.txt`, set by `Scripts/stamp-sdk.sh` before signing).
- `check-bundle.sh --release` also pins the linker (`Scripts/linker-version.txt`), so the gate needs that Xcode. A later one moves both paths, the one in `hosted-look.yml` and the constant together, in a candidate of its own.

## Runbook: publish failed halfway

Symptom: job 2 (`publish`) failed after some objects reached the bucket (the rc.2 shape), or after the Hosting deploy but before the GitHub Release.

1. Transient failure (GCS 5xx, network, Firebase timeout, missed approval): use **Re-run failed jobs** on the tag's run. Job 2 resumes: an identical DMG is skipped; the remaining uploads, the deploy and the GitHub Release are idempotent. If the cause is a bug in the workflow itself, a re-run cannot help (it runs the tagged commit's workflow); fix it on `main` and cut the next version, after rolling the channel back (step 4) if the half-published state is wrong.
2. If `publish.sh` stops with "already exists with different bytes", do not delete anything; confirm byte identity by hand: `curl -fsSL https://storage.googleapis.com/mtats-releases/releases/mtats-X.Y.Z.dmg | shasum -a 256` and compare with `mtats-X.Y.Z.dmg.sha256` in the run's `release` artifact (`gh run download <run-id> -n release`). Identical → a stale read; re-run. Different → the name is burned; cut the next version.
3. If "could not determine whether … exists": a transient or permission error; re-run once it clears.
4. Rollback (a bad release must be pulled, or a half-published channel must be reverted): list generations with `gcloud storage ls -a gs://mtats-releases/appcast.xml` (or `beta/appcast.xml`, `latest.json`), restore the previous one with `gcloud storage cp gs://mtats-releases/appcast.xml#<generation> gs://mtats-releases/appcast.xml` (same for `latest.json`), then run `site.yml` from `main` via **Actions → site → Run workflow** (`gh workflow run site.yml --ref main`) so Hosting serves the restored objects. Verify with `curl -s https://mtats.app/appcast.xml` and `curl -sI https://mtats.app/download`. Object versioning keeps noncurrent generations for 90 days.

The design behind the pipeline, which `spec §…` comments in `Scripts/` cite, is in [`archive/`](archive/2026-10-11-release-pipeline-design.md).
