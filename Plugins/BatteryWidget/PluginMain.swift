// Plugins/BatteryWidget/PluginMain.swift
// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit
import BatteryCore

@objc(BatteryPluginMain) public class BatteryPluginMain: NSObject, PluginEntry {
    public static func makeWidgets() -> [MTatsWidget] { BatteryWidget.ifPresent() }
}
