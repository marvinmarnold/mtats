# mtats

A small system monitor for your Mac's menu bar.

It shows CPU, memory, GPU and network use. Click an item to see the details.

Requires macOS 26 or later, Apple silicon.

## Install

Download the disk image from <https://mtats.app/download>, open it and drag mtats to Applications.

## Build from source

You need Xcode 26.6 or later. Build, run the tests, then start a debug build:

```
swift build --build-system swiftbuild
Scripts/swift-test.sh
Scripts/dev.sh
```

`Scripts/dev.sh` quits a running copy of mtats, packages the app and opens it. With `--watch` it does that again each time a source file changes.

## License

MIT, see [`LICENSE`](LICENSE).
