// SPDX-License-Identifier: MIT
import SwiftUI

public struct NetworkMenuBarView: View {
    @ObservedObject var source: NetworkMetricsSource
    public init(source: NetworkMetricsSource) { self.source = source }
    var down: Double { source.latest?.rxBytesPerSec ?? 0 }
    var up: Double { source.latest?.txBytesPerSec ?? 0 }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            rateRow("arrow.down", .blue, down)
            rateRow("arrow.up", .orange, up)
        }
        .font(.system(size: 9, weight: .medium))
    }

    private func rateRow(_ symbol: String, _ tint: Color, _ bytesPerSec: Double) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 8)
            Text(RateFormat.string(bytesPerSec)).monospacedDigit()
        }
    }
}

public struct NetworkDetailView: View {
    @ObservedObject var source: NetworkMetricsSource
    public init(source: NetworkMetricsSource) { self.source = source }
    func localIPText(_ s: NetworkSnapshot) -> String { s.localIPv4 ?? "unavailable" }
    func publicIPText(_ s: NetworkSnapshot) -> String { source.publicIPLookupEnabled ? s.publicIP ?? "unavailable" : "lookup off" }
    func interfaceRows(_ s: NetworkSnapshot) -> [(name: String, rate: String)] {
        s.perInterface.keys.sorted().map { ($0, RateFormat.string(s.perInterface[$0] ?? 0)) }
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Network", systemImage: "network").font(.headline)
            if let s = source.latest {
                rateLine("arrow.down", .blue, "Download", s.rxBytesPerSec)
                rateLine("arrow.up", .orange, "Upload", s.txBytesPerSec)
                Divider()
                infoRow("Local IP", localIPText(s))
                infoRow("Public IP", publicIPText(s))
                if source.publicIPLookupEnabled {
                    Button("Refresh public IP") { source.refreshPublicIPNow() }
                        .controlSize(.small)
                }
                ForEach(interfaceRows(s), id: \.name) { infoRow($0.name, $0.rate) }
            } else {
                Text("Waiting for data…").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11))
        .padding(12)
        .frame(width: 260, alignment: .leading)
    }

    private func rateLine(_ symbol: String, _ tint: Color, _ label: String, _ bytesPerSec: Double) -> some View {
        HStack {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 12)
            Text(label)
            Spacer()
            Text(RateFormat.string(bytesPerSec)).monospacedDigit()
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().textSelection(.enabled)
        }
    }
}
