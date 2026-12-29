// Plugins/AgentsWidget/PluginMain.swift
// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit
import AgentsCore

@objc(AgentsPluginMain) public class AgentsPluginMain: NSObject, PluginEntry {
    public static func makeWidgets() -> [MTatsWidget] { [AgentsWidget()] }
}
