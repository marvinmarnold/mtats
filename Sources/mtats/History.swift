// SPDX-License-Identifier: MIT
import SwiftUI

/// One load from 0 to 1 and when it was read.
struct Sample: Equatable { let time: Date; let value: Double }

/// The last loads of one widget, in memory only (docs/budgets.md row 6): the oldest makes room for the newest.
struct History {
    static let capacity = 300
    private var held: [Sample] = []
    private var oldest = 0

    mutating func append(_ value: Double, at time: Date) {
        let sample = Sample(time: time, value: min(max(value, 0), 1))
        guard held.count == Self.capacity else { return held.append(sample) }
        held[oldest] = sample
        oldest = (oldest + 1) % Self.capacity
    }

    /// Oldest first.
    var samples: [Sample] { Array(held[oldest...] + held[..<oldest]) }
}

/// Where a sample stands in the graph. The scale is always 0 to 100%, and each sample has a column of its own with
/// the newest at the right edge, so that one new sample moves the graph by one column.
enum GraphAxis {
    static func x(_ index: Int, of count: Int, width: CGFloat, columns: Int = History.capacity) -> CGFloat {
        width - CGFloat(count - 1 - index) * width / CGFloat(columns - 1)
    }

    static func y(_ value: Double, height: CGFloat) -> CGFloat { height * (1 - CGFloat(min(max(value, 0), 1))) }

    /// The sample nearest to `x`; left of the first one, the first.
    static func index(at x: CGFloat, of count: Int, width: CGFloat, columns: Int = History.capacity) -> Int? {
        guard count > 0, width > 0 else { return nil }
        let back = Int(((width - x) * CGFloat(columns - 1) / width).rounded())
        return min(max(count - 1 - back, 0), count - 1)
    }

    static func span(_ seconds: TimeInterval) -> String {
        seconds < 90 ? "Last \(Int(seconds.rounded())) s" : "Last \(Int((seconds / 60).rounded())) min"
    }
}

/// The history under a widget's title, with the value and time under the pointer.
struct HistoryGraph: View {
    let title: String
    let samples: [Sample]
    @State private var pointer: CGFloat?
    private let width = Grid.width - 2 * Grid.margin

    var body: some View {
        let span = GraphAxis.span(samples.last!.time.timeIntervalSince(samples[0].time))
        let peak = "peak \(percent(samples.map(\.value).max()!))"
        let hovered = pointer.flatMap { GraphAxis.index(at: $0, of: samples.count, width: width) }.map { samples[$0] }
        VStack(spacing: 2) {
            HStack {
                Text(span)
                Spacer()
                Text(hovered.map { "\(percent($0.value)) at \($0.time.formatted(date: .omitted, time: .standard))" } ?? peak)
            }
            .font(.system(size: 10)).foregroundStyle(.secondary)
            Canvas { context, size in
                for mark in [0, 0.5, 1] {
                    let y = min(max(GraphAxis.y(mark, height: size.height), 0.5), size.height - 0.5)
                    context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                                   with: .color(.primary.opacity(0.12)), lineWidth: 1)
                }
                let points = samples.indices.map {
                    CGPoint(x: GraphAxis.x($0, of: samples.count, width: size.width), y: GraphAxis.y(samples[$0].value, height: size.height))
                }
                context.fill(Path { $0.addLines(points + [CGPoint(x: size.width, y: size.height), CGPoint(x: points[0].x, y: size.height)]) },
                             with: .color(.accentColor.opacity(0.25)))
                context.stroke(Path { $0.addLines(points) }, with: .color(.accentColor), lineWidth: 1.2)
                if let hovered, let index = samples.firstIndex(of: hovered) {
                    context.stroke(Path { $0.move(to: CGPoint(x: points[index].x, y: 0)); $0.addLine(to: CGPoint(x: points[index].x, y: size.height)) },
                                   with: .color(.primary.opacity(0.5)), lineWidth: 1)
                }
            }
            .frame(height: 36)
            .contentShape(Rectangle())
            .onContinuousHover { if case .active(let at) = $0 { pointer = at.x } else { pointer = nil } }
        }
        .padding(.horizontal, Grid.margin).padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) history")
        .accessibilityValue("now \(percent(samples.last!.value)), \(peak), \(span.lowercased())")
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
}
