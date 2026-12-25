# Contributing to mtats

Bug reports and small fixes are welcome. For a feature, open an issue before you write code: the project keeps a short list of things it will not build, and an issue is the quick way to find out.

A security problem never goes in a public issue. Report it as [`SECURITY.md`](SECURITY.md) says.

## Build and test

Build and test as the [README](README.md#build-from-source) says. Before you open a pull request, run `make gate`: `build-test` starts with the same checks.

Start the app with `open` or `Scripts/dev.sh`, never by running its binary from a shell: macOS can then hide its menu bar items. `Scripts/dev.sh` quits the copy it started before from this checkout, packages the app and opens it; with `--watch` it does that again each time a source file changes.

## Pull requests

- `build-test` and `release-rehearsal` must pass. Their steps are in [`.github/workflows/ci.yml`](.github/workflows/ci.yml).
- Use conventional commit subjects, such as `fix: keep menu bar items across display changes`.
- If you add a feature, say how many lines of product code it adds. Product code is the Swift under `Sources/` and `Plugins/`, `Package.swift`, and the `Info.plist` of each built-in widget.
