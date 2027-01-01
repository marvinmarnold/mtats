// SPDX-License-Identifier: MIT
import Foundation

/// Fixed-width throughput text in decimal units, as the Disk widget counts. The unit is padded to the widest one, and
/// the step is at 999.95 because "1000.0" is a character wider: the text never changes width with the magnitude.
public enum RateFormat {
    private static let units = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]

    public static func string(_ bytesPerSec: Double) -> String {
        var value = max(bytesPerSec, 0)
        var index = 0
        while value >= 999.95, index < units.count - 1 {
            value /= 1000
            index += 1
        }
        let unit = units[index].padding(toLength: 5, withPad: " ", startingAt: 0)
        return String(format: "%5.1f %@", value, unit)
    }
}
