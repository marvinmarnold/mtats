# mtats

See which agent needs you. A small system monitor for your Mac's menu bar.

It shows CPU, memory, GPU and network use, with history graphs and the busiest apps, and the coding agents running on your Mac. Click an item to see the details, or an agent to bring its terminal tab to the front. Disk and battery readings can be switched on in Settings.

Requires macOS 15 or later, Apple silicon.

## Install

1. Download the disk image from <https://mtats.app/download> and open it.
2. Drag mtats to Applications.
3. Open mtats from Applications.

What changed: [Releases](https://github.com/marvinmarnold/mtats/releases).

mtats lives in the menu bar and has no Dock icon. It checks for updates once a day; a switch in Settings turns that off.

## Under the prompt

An add-on for Claude Code draws a few lines under the prompt: what would stop if you closed the tab, each helper, and a token score for today. In Claude Code:

```
/plugin install mtats --marketplace marvinmarnold/mtats
```

It starts with the next session; more in [`mods/mtats/README.md`](mods/mtats/README.md).

mtats is independently developed and is not affiliated with, endorsed by or sponsored by the companies whose tools are named on this page.

## Privacy

mtats has no telemetry, no crash reporting and no accounts; what it sends, and to whom, is listed at https://mtats.app/#privacy. Like most websites, mtats.app's host keeps request logs (including IP address, time, path, and app or browser version) for 30 days; we keep only weekly totals.

The mtats add-on for your coding agent's terminal makes no network request and saves no prompt or answer. It keeps token counts, with session ids and project folder names, on your Mac. What it reads, writes and deletes: [`mods/mtats/README.md`](mods/mtats/README.md).

## Build from source

You need Xcode 27.1 or later. Build, run the tests, package the app as a debug build, then start it:

```
swift build
swift test
Scripts/package-app.sh
open -n .build/mtats.app
```

Quit a copy of mtats that is already running before you start another: "Quit mtats" is in its Settings.

## Contributing and security

- Bug reports and small fixes are welcome: see [`CONTRIBUTING.md`](CONTRIBUTING.md).
- Report a security problem privately: see [`SECURITY.md`](SECURITY.md).

## Plan limits

From 0.4.3 mtats shows how much of another tool's plan is used, read from a small file on your Mac that something else writes, in the format at <https://mtats.app/agents-format>.

`mtats top` is in development too, and in no release yet: one screen in a terminal with the Mac's readings and its coding agents, narrow enough for a phone connected over SSH. A release that carries it will run it as `/Applications/mtats.app/Contents/Helpers/mtats-agent top`.

## License

MIT, see [`LICENSE`](LICENSE).
