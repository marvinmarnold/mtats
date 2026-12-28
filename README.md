# mtats

A small system monitor for your Mac's menu bar.

It shows CPU, memory, GPU and network use. Click an item to see the details.

Requires macOS 26 or later, Apple silicon.

## Install

1. Download the disk image from <https://mtats.app/download> and open it.
2. Drag mtats to Applications.
3. Open mtats from Applications.

What changed: [Releases](https://github.com/marvinmarnold/mtats/releases).

mtats lives in the menu bar and has no Dock icon. It checks for updates once a day; a switch in Settings turns that off.

## Privacy

mtats has no telemetry, no crash reporting and no accounts; what it sends, and to whom, is listed at https://mtats.app/#privacy. Like most websites, mtats.app's host keeps request logs (including IP address, time, path, and app or browser version) for 30 days; we keep only weekly totals.

## Build from source

You need Xcode 26.6 or later. Build, run the tests, package the app as a debug build, then start it:

```
swift build --build-system swiftbuild
Scripts/swift-test.sh
Scripts/package-app.sh
open -n .build/mtats.app
```

Quit a copy of mtats that is already running before you start another: "Quit mtats" is in its Settings.

## Contributing and security

- Bug reports and small fixes are welcome: see [`CONTRIBUTING.md`](CONTRIBUTING.md).
- Report a security problem privately: see [`SECURITY.md`](SECURITY.md).

## In development

A reading for a coding agent's plan limits is in development and is in no release yet; the draft file format is at <https://mtats.app/agents>.

## License

MIT, see [`LICENSE`](LICENSE).
