// swift-tools-version:5.9
// SPDX-License-Identifier: MIT
// A package of its own: SwiftPM folds a target of the same package into an executable (ADR-0005).
import PackageDescription

let package = Package(
    name: "MTatsPluginKit",
    platforms: [.macOS("26.0")],
    products: [.library(name: "MTatsPluginKit", type: .dynamic, targets: ["MTatsPluginKit"])],
    targets: [.target(name: "MTatsPluginKit", path: ".", exclude: ["Package.swift"])]
)
