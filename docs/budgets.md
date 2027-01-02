# Budgets

What the app may cost. Each proposal names the row it spends from, and rows 3 to 20 come on top of row 1 (row 21 is a total). All figures are kernel counters read for the app's own process and averaged over at least 30 s after a 10 s warm-up, on Apple silicon. Wakeups are interrupt wakeups a second.

CI ceiling: 5 interrupt wakeups a second. It is the ceiling at 1 s.

CI ceiling at 2 s: 3 interrupt wakeups a second

Both are the figures that were in force for the exit reading of phase 2, set on 2026-12-26 after the build that completes it was measured. The plan (`docs/archive/phase-2.md`) had asked for 1.3 times that reading, 4.12 and 2.89. But a pull request is judged by one recording, not by a median, and single recordings of that code, and of the pull request that brought it, read 2.71 to 4.03 at 1 s and 1.45 to 2.45 at 2 s on the two images: a ceiling of 4.12 would fail an unchanged app at random. The price: at 1 s a change that adds one wakeup a second, or nearly two on a quiet run, can pass unseen.

## Rows

| # | What | It may cost at most | Why this number |
|---|---|---|---|
| 1 | The whole app, panels closed, default widgets, at a speed of 1, 2 or 5 s | 2.5 interrupt wakeups a second at 2 s and 4 at 1 s; the CI ceiling above. CPU 2.5 ms/s at 1 s and 1.5 at 2 s. Footprint 25 MB. Threads 6. Disk writes 0. Open sockets 0. Child processes 0, except the one of row 10 while the agents widget is on. Switching a widget on, launch too, sets the next tick 0.5 s from then; no tick is added (ADR-0013). CPU, footprint and threads are recorded for the first ten hosted runs and gated only after that, by a later pull request | 0.1.3 reads about 10 interrupt wakeups a second. More than 1 a second at idle is worth investigating. **Half-way reading of phase 2**, 2026-12-26, `main` at 8857ab5, at 1 s, median of three runs an image, the higher image: R = 5.64 (macOS 26: 5.18, 5.54, 6.03; macOS 27: 5.48, 5.64, 5.89; 60 or 61 ticks of 60 in each). **In force for the exit reading of phase 2:** 5.0 at 1 s and 3.0 at 2 s, in place of the 4 and 2.5 forecast. A change that removes 27 lines of code that nothing needed merged after the reading; its own runs read 5.54 (macOS 26) and 5.59 (macOS 27), so the reading was not repeated. **Exit reading**, 2026-12-26, `main` at 03c8a58, the same way: 3.17 at 1 s and 2.22 at 2 s, both under the figures in force (the runs are under "Measured") |
| 2 | Unseen or short of power | Display asleep or session switched out: 0 interrupt wakeups a second from app timers. Low Power Mode: fixed 5 s, 1.5 interrupt wakeups a second, no network | Nobody is looking |
| 3 | Any panel or window open: dropdown, Settings, first run, guidance | CPU 10 ms/s, 8 interrupt wakeups a second, plus 15 MB; back within 2 MB of the baseline 10 s after closing; no timer of its own. Opening the panel sets the next tick 0.7 s from then, adding none; a finished reading that a widget posts is one more draw (ADR-0013) | Opening Settings adds 15 MB in 0.1.3 and keeps it |
| 4 | One more fast widget, for example disk activity | Plus 0.4 ms/s, plus 0 interrupt wakeups a second (it rides the shared tick), plus 3 MB | A widget with its own timer and drawing costs about twice as much |
| 5 | Slow or event widgets: battery, disk space, memory pressure, network path | A system event, or 60 s or slower with 10% tolerance; each at most 0.05 ms/s and 0.05 interrupt wakeups a second over 10 minutes | These values change over minutes, and all four have event sources |
| 6 | History | Memory only, one ring buffer, 64 KB for all series; appended every tick without publishing; the chart draws only while its panel is open, once per tick; no disk in the first 90 days | Six series for 30 minutes at 1 s take 43 KB. The cost of history is drawing, not storage |
| 7 | A graph in the menu bar | Not in version 1. Later: off by default, plus 1 ms/s per graph, no extra interrupt wakeups, and only after the system's menu bar process has been measured | It redraws every tick by definition |
| 8 | Process list and agent process tree | In the app's own process only, off the main thread. A list of the busiest processes: only while its panel is open. The agent tree: every 5 s on the shared tick, also with panels closed, only while the agents widget is on. 2 ms of CPU per scan. Never `top` or `ps` | A scan in the process takes about a millisecond (0.2 ms of CPU for the agent tree on 2026-12-27, 6 sessions and 94 processes, virtual Mac, 8 cores); a command takes many times that |
| 9 | The agent usage reading | No repeating timer while no countdown shows; one folder watcher with 5 s or more of latency; read changed files only, 64 KB per event; publish only when a shown whole percent or reset minute changes; one 60 s timer with 6 s tolerance only while a countdown is in the bar. With ten active writers over 10 minutes: 0.1 ms/s and 0.2 interrupt wakeups a second. Idle: rounds to 0 | Limits move a point at a time; a 5 s delay is invisible |
| 10 | A helper process for the agent usage reading | One: `claude agents --json`, only while the agents widget is on and the display is awake: when a panel is opened, and by itself when a session's file, its process, a background job's state or the daemon's roster has changed, looked at every 30 s (120 s in Low Power Mode), and after 300 s in any case (360 s in Low Power Mode). A session's file holds its status, so a change of status is a change of the file (36 looks at 4 sessions: the list and the files agreed each time). Also at once when the set of sessions that wait for the person changes, at most one such run in 10 s (8 ms/s of child CPU at worst, besides the runs above): at each count (every 5 or 6 s), never in Low Power Mode, the file `<pid>.json` of each running session is opened and three of its fields are read (`sessionId`, `status`, `statusUpdatedAt`). No other file of the folder is opened. Never a long-lived child; killed after 20 s of wall time. On a press on an agent row or an agent link, and then only: the opener's own commands, `claude agents --json` among them (also in simple mode) and `/usr/bin/osascript`, one at a time, `osascript` ended after 60 s (ADR-0013). Any other helper: on a user action, or by itself at most once per provider per 15 minutes and 4 an hour in total; none in Low Power Mode | A helper process costs far more than the app itself. The menu bar says when a session needs the person, so this one cannot wait for a panel. Measured 2026-12-27 (Claude Code 2.1.358, macOS 26.6.2, virtual Mac, 8 cores, 10 runs): 0.06 s of wall time, 0.08 s of CPU, 33 MB peak a call, so 2.7 ms/s of child CPU at 30 s: more than the whole app's own CPU in row 1. Since 2026-12-31 it is started in its simple mode, which loads no hooks or plugins, and not when nothing changed on disk (for that names, sizes and times are looked at). Child CPU is not in the probe's figures |
| 11 | Companion writers for the agent usage reading | They start no process of their own and write 1 KB per session, only when a shown value changed, by rename. At most one child process per call where the user's tool calls them. Neither changes how often that tool calls them | A write on every call would cost more than the reading saves |
| 12 | Update checks | One scheduled check per 24 h on the updater's own scheduler; none added on wake or on opening a panel; at most one stable release a day | It is already so. Candidates are where a fix is proved |
| 13 | Analytics | In the app: 0 requests, 0 bytes, 0 lines. Server logs only | The app collects nothing |
| 14 | Licence check | Free users: 0 requests, nothing on a timer; a locked widget samples nothing. Paying users: 1 request per 24 h through the system's background scheduler with an hour of tolerance, off the main thread; after a failure, the next try 6 h later | One a day is enough; the rest stops retry storms |
| 15 | Public IP | Panels closed: 0 requests. Panel open: 1 per 5 minutes. Path change: 1 after 5 s of quiet | The value shows only in a dropdown |
| 16 | Desktop widget and Shortcuts actions | Not in the first 90 days. Later: 48 timeline reloads a day, writes to the shared container only on change and 1 per 5 minutes | The system's own budget is 40 to 70 refreshes a day |
| 17 | Sensors and Bluetooth, later | 5 s or slower; only while its panel is open unless pinned; plus 1 ms/s when pinned | |
| 18 | Third-party plugins | The same cadence classes; the app times each sample: over 5 ms is logged, over 50 ms three times running suspends the widget | A plugin runs in the app's process and spends its budget |
| 19 | The local gate | A full local gate holds the build machine for under 180 s; the probe runs in CI | A slow gate gets skipped |
| 20 | Checkup | Closed panel: no system call. Open: two scans 0.5 s apart on a background queue at the opening, then one every 5 s; at most 10 ms of CPU a scan and 2 ms a second with about 600 processes; never above 5 ms a second, as the gap grows to 200 times the last scan. Plus 2 MB of footprint | The build machine, about 670 processes, a release package with the panel open for 20 s, the section unfolded against folded (2027-01-01): 0.45 ms a second more, 12 ms more in the first 3 s, 1.9 MB more |
| 21 | Memory after use: a compact copy, its panel opened and closed 6 times, read 10 s after the last close | Footprint 24 MB; at most 1 glass view of a popover left. Read before a release with `Scripts/check-panel-memory.sh <app>`, which prints the fresh figure beside it | A popover that was shown keeps its glass and two surfaces for good (macOS 26.6): 0.4.2, which made one per opening, read 32 to 33 MB, a trial with one kept popover 21 MB (2027-01-01, one run each) |
| 22 | Restart after use (ADR-0014): 60 s without input and the display on after the panel or Settings closed | One one-shot timer after each use, looked at again only when the 60 s are not yet over or something is busy (then once a minute), none otherwise. One process again, footprint 12 MB, items where they stood. Checked on macOS 15, 26 and 27 by `Scripts/ci/restart-check.sh` | What a panel and Settings leave goes only with the process: 27 MB before, 9.8 MB 60 s after (macOS 26.6, one run, 2027-01-01) |

## The probe

The workflow `hosted-look.yml` measures every pull request. The job `probe-build` packages the app once on the macOS 27 image, and `probe-macos-15`, `probe-macos-26` and `probe-macos-27` start that one build and record it for 60 s. On a pull request each job records twice, at 2 s and then at 1 s, each a fresh start, and a run started by hand records at its one speed. A job fails when the app is above the ceiling for the speed, samples less than 80% of its expected ticks, makes a connection, or has other plugin bundles loaded than its eight. Connections are recorded for the whole run by the system's per-process counters (`Scripts/ci/net-record.sh`), which keep a process's line after its connection has closed; a helper's one request shows each time that they are seen, and a listing of the app's files is a second witness. The job `probe-lookup-quiet` starts the same build with the public IP lookup on, opens no panel and fails on any connection in ten minutes. Each launch job also checks that the app's read of the interface counters is neither cut nor rounded on its macOS (`Scripts/ci/counters-check.sh`). The app counts the ticks of its one sampling clock and prints one line for each when started with `--print-ticks`; the probe takes the count at both ends of its window and expects one tick for each interval. A recording without a count fails on that rule, which includes every build from before the count, and a run on an image where `open` does not keep the app's output: the other figures are recorded all the same. The count covers the one clock only, so a widget that still runs a timer of its own can stop sampling unnoticed. A change that costs wakeups names its row. The launch is `Scripts/ci/probe-app.sh`, the rules are `Scripts/ci/probe-check.py`.

A reading is the median of three runs of one commit on each image at a stated speed, and the higher image counts. To take one of `main`: start three runs with `gh workflow run hosted-look.yml --ref main -f run=probe -f speed=1`, fetch each with `gh run download <run id> --dir <new folder>`, and take the median per image of the `result` lines in the `facts.txt` files (`-f app=v0.1.3` measures a release instead). A run whose `menubar_items` does not fit its layout (5 in normal, five of the six widgets on by default have an item; 1 in compact; the recordings above, older than the agents widget, held four) is not used.

**macOS 15** (the minimum since 0.4.1) has no reading yet. Its job `probe-macos-15` is held to the same ceilings as the other two; its figures are added under "Measured" after the first runs.

## CPU and footprint: the comparison before 0.2.0

Identical runs on the build machine differ by up to 2.3 times, so the verdict is a comparison in one session: stable 0.1.5 against the new build. It is taken on the last commit that changes product code, by someone other than the author of that change; after any fix it is all taken again.

- **The two builds.** The old one is the published 0.1.5. The new one is the archive that `probe-build` uploaded for the commit judged (`gh run download <run id> -n probe-build`), so that both sides were built in CI.
- **The copies.** Each side is a copy made by `Scripts/smoke-copy.sh`, started with `open -n <copy> --stdout <log> --args --smoke-test-exit-after=<seconds> -publicIPLookupEnabled '<false/>' -refreshInterval <1 or 2>`, the seconds set beyond the whole recording (600 for one of 120 s with its settling time). A recording is void unless the log's `SMOKE_TEST_LOADED_WIDGET_IDS` line reads exactly `cpu,gpu,network,ram`. Settings is never opened. Update checks are off by themselves: such a copy does not start the updater. Quit each copy by its pid.
- **The recordings.** 0.1.5 and the new build in turns, three recordings of 120 s each at each speed, in one session (`Scripts/ci/probe.py record 120 <out.csv> mtats=<pid>`). No other heavy job runs on the build machine during the session.
- **The verdict**, by the medians: the new build costs no more than 0.1.5 at 2 s, and at 1 s at most 0.86 of what 0.1.5 costs. One repeat session is allowed; the verdict is then taken over all the recordings of both sessions, and nothing else is repeated. The 0.86 may be re-set once, to the ratio read after one pull request has tried to close the gap, never above 1.0. The rule at 2 s and the footprint's limit are never re-set.
- **Footprint:** the largest footprint at the end of the new build's recordings, at most 25 MB (the updater is not started in such a copy).
- **Targets:** the medians are recorded beside 1.8 ms of CPU a second at 2 s and 3.0 at 1 s; one above its target while the comparison passes is recorded and stops nothing.

## Measured

CPU is ms a second. The two system processes are `WindowServer` and the process that hosts the menu bar (`ControlCenter` on macOS 15 and 26, `MenuBarAgent` on macOS 27), each while the app ran and in 20 s after it quit; their cells are the median and, in brackets, the highest of the three runs. They are observed, not budgeted.

| Date | Version or commit | Image | Layout | Speed | Interrupt wakeups/s | CPU ms/s | Footprint MB | Threads | WindowServer with the app | WindowServer after quit | Menu bar process with the app | Menu bar process after quit |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 2026-12-25 | 0.1.3 | `macos-26` (26.7.3) | normal | 1 s | 10.07 | 8.78 | 18.28 | 3 | 9.57 (10.61) | 0.64 (0.68) | 1.16 (1.52) | 0.01 (0.57) |
| 2026-12-25 | 0.1.3 | **`xcode-27` (27.0.1), counts** | normal | 1 s | **10.46** | **8.93** | **19.44** | 4 | 6.71 (6.87) | 0.80 (8.32) | 0.49 (1.08) | 0.00 (2.02) |

The figure that counts for 0.1.3 is the higher image's, macOS 27: 10.46 interrupt wakeups a second, 8.93 ms of CPU a second, 19.44 MB. The three runs read 9.95, 10.07 and 11.23 on macOS 26 and 9.73, 10.46 and 12.02 on macOS 27.

**The exit reading of phase 2**, 2026-12-26, `main` at 03c8a58, three runs an image at each speed, every expected tick seen, no connection by the app. The macOS 26 image counts, as the higher one.

| Speed | Image | Interrupt wakeups/s, the three runs | Median | CPU ms/s | Footprint MB |
|---|---|---|---|---|---|
| 1 s | **`macos-26`, counts** | 2.98, 3.17, 3.45 | **3.17** | 5.86, 4.31, 3.30 | 18.52, 18.46, 18.36 |
| 1 s | `xcode-27` | 2.71, 2.73, 2.78 | 2.73 | 5.45, 5.19, 5.14 | 19.27, 19.10, 19.56 |
| 2 s | **`macos-26`, counts** | 2.15, 2.22, 2.45 | **2.22** | 2.05, 4.01, 4.43 | 18.41, 18.35, 18.53 |
| 2 s | `xcode-27` | 1.58, 1.70, 1.80 | 1.70 | 3.98, 3.26, 2.35 | 19.77, 19.24, 19.69 |

**The comparison before 0.2.0**, 2026-12-26, on the build machine (a virtual Mac on Apple M4 Pro, macOS 26.6.2), by the recipe above: 0.1.5 against the build of `main` at 03c8a58, twelve counted recordings in one session. Four more were void and were taken again, by a rule fixed before the session and not in the recipe: a recording does not count if, while it runs, the load goes above 8, a build or test process above 20% of a core, or any process above 80%. It passed.

| Speed | 0.1.5, CPU ms/s | Median | New build, CPU ms/s | Median | New / old | Allowed | Target |
|---|---|---|---|---|---|---|---|
| 1 s | 4.945, 7.480, 5.689 | 5.689 | 5.677, 3.432, 3.294 | 3.432 | 0.60 | 0.86 | 3.0: missed |
| 2 s | 4.322, 4.598, 1.668 | 4.322 | 2.960, 1.691, 1.829 | 1.829 | 0.42 | 1.0 | 1.8: missed |

The largest footprint of the new build was 18.86 MB, of 25 allowed. The CPU figures spread widely, and in two of the six neighbouring pairs the new build read higher, so the ratios are rough. Interrupt wakeups are steady and separate the builds clearly: medians of 9.17 against 2.38 at 1 s, and 4.37 against 1.36 at 2 s.

**Half the cost**, 2026-12-31, the published release 0.4.2-rc.1 (before) and the build that became 0.4.2-rc.3 (after), on the build machine while it was quiet (virtual Mac, macOS 26.6.2, eight cores): test copies one at a time beside the installed app, old and new alternating, panels closed, three runs each of 60 s after 24 s of running, median. CPU is ms a second, footprint MB.

| | Before | After |
|---|---|---|
| The app's own CPU | 7.16 | 4.17 |
| The `claude agents --json` helper | 3.00 | 0.27 (worked out) |
| Both, median of the runs' totals | 10.34 | 4.44 (43%) |
| Footprint at rest | 19.4 | 9.6 |

No helper launch fell into the 60 s windows of the new build; its 0.27 is worked out from one launch of 0.08 s of CPU every 300 s; it is more while sessions change. The pairs of neighbouring runs gave 42, 53 and 45%. 0.4.2-rc.2, which still started the helper after 60 s in any case, reached 58% in the same test. The installed copy stood at 12.3 MB after about 50 minutes. The CPU figures move with the machine's load, so only figures of one such test are compared.

What made the difference: the menu bar labels are drawn with AppKit, folders are read without Foundation, `claude` is started only when its list may have changed or after five minutes, a closed panel and Settings window free their views, and malloc is asked to save memory (`LSEnvironment`, `MallocSpaceEfficient`).
