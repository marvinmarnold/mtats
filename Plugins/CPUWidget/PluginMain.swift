// Plugins/CPUWidget/PluginMain.swift
// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit
import CPUCore

@objc(CPUPluginMain) public class CPUPluginMain: NSObject, PluginEntry {
    public static func makeWidgets() -> [MTatsWidget] { [CPUWidget()] }
}
