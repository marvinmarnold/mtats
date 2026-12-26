// SPDX-License-Identifier: MIT
import SwiftUI

public struct RAMMenuBarView: View {
    @ObservedObject var source: RAMMetricsSource
    public init(source: RAMMetricsSource) { self.source = source }
    var used: Double { source.latest?.usedFraction ?? 0 }
    static func percentText(_ fraction: Double) -> String { String(format: "%3.0f%%", fraction * 100) }
    public var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "memorychip")
            Text(Self.percentText(used))
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(usageTint(used))
    }
}

public struct RAMDetailView: View {
    @ObservedObject var source: RAMMetricsSource
    public init(source: RAMMetricsSource) { self.source = source }
    static func usedText(_ fraction: Double) -> String { String(format: "Used  %.0f%%", fraction * 100) }
    static func bytesText(_ bytes: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory) }
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Memory", systemImage: "memorychip").font(.headline)
            if let s = source.latest {
                ProgressView(value: s.usedFraction).tint(usageTint(s.usedFraction))
                Text(Self.usedText(s.usedFraction)).monospacedDigit().font(.system(size: 11))
                Divider()
                row("Wired", s.wiredBytes)
                row("Active", s.activeBytes)
                row("Inactive", s.inactiveBytes)
                row("Compressed", s.compressedBytes)
                row("Free", s.freeBytes)
            } else {
                Text("Waiting for data…").foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 260, alignment: .leading)
    }

    private func row(_ label: String, _ bytes: UInt64) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(Self.bytesText(bytes)).monospacedDigit()
        }
        .font(.system(size: 11))
    }
}

private func usageTint(_ fraction: Double) -> Color {
    switch fraction {
    case 0.9...: return .red
    case 0.75...: return .orange
    default: return .primary
    }
}
