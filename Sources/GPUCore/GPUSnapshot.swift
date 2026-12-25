// SPDX-License-Identifier: MIT
import Foundation

public struct GPUSnapshot: Equatable {
    public let utilization: Double? // nil means "N/A" — never show a fabricated number
    public init(utilization: Double?) {
        self.utilization = utilization
    }
}
