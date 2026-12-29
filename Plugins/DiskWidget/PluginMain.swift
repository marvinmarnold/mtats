// Plugins/DiskWidget/PluginMain.swift
// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit
import DiskCore

@objc(DiskPluginMain) public class DiskPluginMain: NSObject, PluginEntry {
    public static func makeWidgets() -> [MTatsWidget] { [DiskWidget()] }
}
