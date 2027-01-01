// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit
import CheckupCore

@objc(CheckupPluginMain) public class CheckupPluginMain: NSObject, PluginEntry {
    public static func makeWidgets() -> [MTatsWidget] { [CheckupWidget()] }
}
