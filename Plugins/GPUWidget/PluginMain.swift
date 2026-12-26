// Plugins/GPUWidget/PluginMain.swift
// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit
import GPUCore

@objc(GPUPluginMain) public class GPUPluginMain: NSObject, PluginEntry {
    public static func makeWidgets() -> [MTatsWidget] { [GPUWidget()] }
}
