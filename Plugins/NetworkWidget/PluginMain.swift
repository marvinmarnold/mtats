// Plugins/NetworkWidget/PluginMain.swift
// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit
import NetworkCore

@objc(NetworkPluginMain) public class NetworkPluginMain: NSObject, PluginEntry {
    public static func makeWidgets() -> [MTatsWidget] { [NetworkWidget()] }
}
