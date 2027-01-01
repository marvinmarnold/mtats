# One universal binary, Apple silicon and Intel

Since 2027-01, mtats ships arm64 and x86_64 in every Mach-O file, with macOS 15.0 as the floor. This replaces the Apple-silicon-only part of ADR-0003; the rest of that decision stands. The owner asked for the app to run on as many Macs as is sensible, and Intel costs little: no product code is per architecture, and there are no SMC or temperature reads to double.

Each architecture is built on its own and joined with `lipo`, which keeps the layout of a single-architecture build. The bundle check proves both architectures and the floor in every Mach-O file, Sparkle's parts included. A reading that Intel does not give shows nothing: one kind of core means no core groups, and of two GPUs the busier one that reports is shown. The cost budgets of `docs/budgets.md` are measured on Apple silicon only. Intel is tested on GitHub's virtual machines, which go when GitHub drops Intel after the macOS 15 image retires (fall 2027).
