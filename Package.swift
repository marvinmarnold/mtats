// swift-tools-version:5.9
// SPDX-License-Identifier: MIT
import PackageDescription

let kit: Target.Dependency = .product(name: "MTatsPluginKit", package: "MTatsPluginKit")

let package = Package(
    name: "mtats",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "CPUWidget", type: .dynamic, targets: ["CPUWidget"]),
        .library(name: "RAMWidget", type: .dynamic, targets: ["RAMWidget"]),
        .library(name: "NetworkWidget", type: .dynamic, targets: ["NetworkWidget"]),
        .library(name: "GPUWidget", type: .dynamic, targets: ["GPUWidget"]),
        .library(name: "AgentsWidget", type: .dynamic, targets: ["AgentsWidget"]),
        .executable(name: "mtats", targets: ["mtats"]),
    ],
    dependencies: [.package(path: "Sources/MTatsPluginKit")],
    targets: [
        .target(name: "CPUCore", dependencies: [kit]),
        .testTarget(name: "CPUCoreTests", dependencies: ["CPUCore"]),
        .target(name: "CPUWidget", dependencies: ["CPUCore", kit], path: "Plugins/CPUWidget", exclude: ["Info.plist"]),
        .target(name: "RAMCore", dependencies: [kit]),
        .testTarget(name: "RAMCoreTests", dependencies: ["RAMCore"]),
        .target(name: "RAMWidget", dependencies: ["RAMCore", kit], path: "Plugins/RAMWidget", exclude: ["Info.plist"]),
        .target(name: "NetworkCore", dependencies: [kit]),
        .testTarget(name: "NetworkCoreTests", dependencies: ["NetworkCore"]),
        .target(name: "NetworkWidget", dependencies: ["NetworkCore", kit], path: "Plugins/NetworkWidget", exclude: ["Info.plist"]),
        .target(name: "GPUCore", dependencies: [kit]),
        .testTarget(name: "GPUCoreTests", dependencies: ["GPUCore"]),
        .target(name: "GPUWidget", dependencies: ["GPUCore", kit], path: "Plugins/GPUWidget", exclude: ["Info.plist"]),
        .target(name: "AgentsCore", dependencies: [kit]),
        .testTarget(name: "AgentsCoreTests", dependencies: ["AgentsCore"]),
        .target(name: "AgentsWidget", dependencies: ["AgentsCore", kit], path: "Plugins/AgentsWidget", exclude: ["Info.plist"]),
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
        ),
        .executableTarget(name: "mtats", dependencies: [kit, "Sparkle"]),
        .target(name: "AgentsTool", dependencies: ["AgentsCore"], path: "Tools/AgentsTool"),
        .testTarget(name: "AgentsToolTests", dependencies: ["AgentsTool", "AgentsCore"]),
        .executableTarget(name: "mtats-agent", dependencies: ["AgentsTool", "AgentsCore"], path: "Tools/mtats-agent"),
        .testTarget(name: "mtatsTests", dependencies: ["mtats", "CPUCore", "RAMCore", "GPUCore", "NetworkCore", kit, "Sparkle"]),
    ]
)
