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
        .library(name: "DiskWidget", type: .dynamic, targets: ["DiskWidget"]),
        .library(name: "BatteryWidget", type: .dynamic, targets: ["BatteryWidget"]),
        .executable(name: "mtats", targets: ["mtats"]),
    ],
    dependencies: [.package(path: "Sources/MTatsPluginKit")],
    targets: [
        .target(name: "ProcessCore"),
        .testTarget(name: "ProcessCoreTests", dependencies: ["ProcessCore"]),
        .target(name: "CPUCore", dependencies: ["ProcessCore", kit]),
        .testTarget(name: "CPUCoreTests", dependencies: ["CPUCore"]),
        .target(name: "CPUWidget", dependencies: ["CPUCore", kit], path: "Plugins/CPUWidget", exclude: ["Info.plist"]),
        .target(name: "RAMCore", dependencies: ["ProcessCore", kit]),
        .testTarget(name: "RAMCoreTests", dependencies: ["RAMCore"]),
        .target(name: "RAMWidget", dependencies: ["RAMCore", kit], path: "Plugins/RAMWidget", exclude: ["Info.plist"]),
        .target(name: "NetworkCore", dependencies: [kit]),
        .testTarget(name: "NetworkCoreTests", dependencies: ["NetworkCore"]),
        .target(name: "NetworkWidget", dependencies: ["NetworkCore", kit], path: "Plugins/NetworkWidget", exclude: ["Info.plist"]),
        .target(name: "GPUCore", dependencies: [kit]),
        .testTarget(name: "GPUCoreTests", dependencies: ["GPUCore"]),
        .target(name: "GPUWidget", dependencies: ["GPUCore", kit], path: "Plugins/GPUWidget", exclude: ["Info.plist"]),
        .target(name: "DiskCore", dependencies: [kit]),
        .testTarget(name: "DiskCoreTests", dependencies: ["DiskCore"]),
        .target(name: "DiskWidget", dependencies: ["DiskCore", kit], path: "Plugins/DiskWidget", exclude: ["Info.plist"]),
        .target(name: "BatteryCore", dependencies: [kit]),
        .testTarget(name: "BatteryCoreTests", dependencies: ["BatteryCore"]),
        .target(name: "BatteryWidget", dependencies: ["BatteryCore", kit], path: "Plugins/BatteryWidget", exclude: ["Info.plist"]),
        .target(name: "AgentOpen"),
        .testTarget(name: "AgentOpenTests", dependencies: ["AgentOpen"]),
        .target(name: "AgentsCore", dependencies: ["AgentOpen", "ProcessCore"]),
        .testTarget(name: "AgentsCoreTests", dependencies: ["AgentsCore", "AgentsSettings", "AgentsWidget", "mtats-agent"]),
        .target(name: "AgentsWidget", dependencies: ["AgentOpen", "AgentsCore", kit], path: "Plugins/AgentsWidget", exclude: ["Info.plist"]),
        .target(name: "AgentsSettings"),
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
        ),
        .executableTarget(name: "mtats", dependencies: ["AgentOpen", "AgentsSettings", kit, "Sparkle"]),
        .executableTarget(name: "mtats-agent", dependencies: ["AgentOpen", "AgentsCore"], path: "Tools/mtats-agent"),
        .testTarget(name: "mtatsTests", dependencies: ["mtats", "CPUCore", "RAMCore", "GPUCore", "NetworkCore", kit, "Sparkle"]),
    ]
)
