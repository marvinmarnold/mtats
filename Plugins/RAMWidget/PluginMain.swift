// Plugins/RAMWidget/PluginMain.swift
// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit
import RAMCore

@objc(RAMPluginMain) public class RAMPluginMain: NSObject, PluginEntry {
    public static func makeWidgets() -> [MTatsWidget] { [RAMWidget()] }
}
