// swift-tools-version:5.9
// SPDX-License-Identifier: MIT
import PackageDescription

let kit: Target.Dependency = .product(name: "MTatsPluginKit", package: "MTatsPluginKit")
/// Each built-in widget is a library with its tests and a bundle on top; `needs` is what the library uses besides the kit.
let widgets: [(name: String, needs: [Target.Dependency])] = [
    ("CPU", ["ProcessCore"]), ("RAM", ["ProcessCore"]), ("Network", []), ("GPU", []), ("Disk", []), ("Battery", []), ("Checkup", ["ProcessCore"]),
]
let package = Package(
    name: "mtats",
    platforms: [.macOS("15.0")],
    products: widgets.map { .library(name: $0.name + "Widget", type: .dynamic, targets: [$0.name + "Widget"]) } + [
        .library(name: "AgentsWidget", type: .dynamic, targets: ["AgentsWidget"]),
        .executable(name: "mtats", targets: ["mtats"]),
    ],
    dependencies: [.package(path: "Sources/MTatsPluginKit")],
    targets: [
        .target(name: "ProcessCore"),
        .testTarget(name: "ProcessCoreTests", dependencies: ["ProcessCore"]),
        .target(name: "AgentOpen"),
        .testTarget(name: "AgentOpenTests", dependencies: ["AgentOpen"]),
        .target(name: "AgentsCore", dependencies: ["AgentOpen", "ProcessCore"]),
        .testTarget(name: "AgentsCoreTests", dependencies: ["AgentsCore", "AgentsWidget", "mtats-agent"]),
        .target(name: "AgentsWidget", dependencies: ["AgentOpen", "AgentsCore", kit], path: "Plugins/AgentsWidget", exclude: ["Info.plist"]),
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
        ),
        .executableTarget(name: "mtats", dependencies: ["AgentOpen", "ProcessCore", kit, "Sparkle"]),
        .executableTarget(name: "mtats-agent", dependencies: ["AgentOpen", "AgentsCore"], path: "Tools/mtats-agent"),
        .testTarget(name: "mtatsTests", dependencies: ["mtats", "AgentsCore", "AgentsWidget", "CPUCore", "RAMCore", "GPUCore", "NetworkCore", "CheckupCore", "ProcessCore", "BatteryCore", "DiskCore", kit, "Sparkle"]),
    ] + widgets.flatMap { name, needs -> [Target] in [
        .target(name: name + "Core", dependencies: needs + [kit]),
        .testTarget(name: name + "CoreTests", dependencies: [.target(name: name + "Core")]),
        .target(name: name + "Widget", dependencies: [.target(name: name + "Core"), kit],
                path: "Plugins/\(name)Widget", exclude: ["Info.plist"]),
    ] }
)
