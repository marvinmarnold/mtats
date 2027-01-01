// SPDX-License-Identifier: MIT
import SwiftUI

/// One load from 0 to 1 and when it was read.
struct Sample: Equatable, Codable { let time: Date; let value: Double }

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
/// the newest at the right edge. Where nothing was measured, as in sleep, a few columns stay empty.
enum GraphAxis {
    static let gapColumns = 8

    /// The runs of samples that were measured one after another: a new one starts after a silence of more than three
    /// usual intervals, and never after less than 16 s, as Low Power Mode alone slows the clock to 5 s.
    static func pieces(_ times: [Date]) -> [Range<Int>] {
        guard !times.isEmpty else { return [] }
        let steps = zip(times.dropFirst(), times).map { $0.timeIntervalSince($1) }
        let limit = max(3 * (steps.isEmpty ? 0 : steps.sorted()[steps.count / 2]), 16)
        let starts = [0] + steps.indices.filter { steps[$0] > limit }.map { $0 + 1 }
        return zip(starts, starts.dropFirst() + [times.count]).map { $0..<$1 }
    }

    static func x(_ pieces: [Range<Int>], width: CGFloat, columns: Int = History.capacity) -> [CGFloat] {
        let count = pieces.last?.upperBound ?? 0
        return pieces.enumerated().flatMap { number, piece in
            piece.map { width - CGFloat(count - 1 - $0 + (pieces.count - 1 - number) * gapColumns) * width / CGFloat(columns - 1) }
        }
    }

    static func y(_ value: Double, height: CGFloat) -> CGFloat { height * (1 - CGFloat(min(max(value, 0), 1))) }

    /// The sample nearest to `x`.
    static func index(at x: CGFloat, in positions: [CGFloat]) -> Int? {
        positions.indices.min { abs(positions[$0] - x) < abs(positions[$1] - x) }
    }

    /// The time that was measured, and no "last" when there are holes in it.
    static func span(_ times: [Date], _ pieces: [Range<Int>]) -> String {
        let seconds = pieces.reduce(0) { $0 + times[$1.upperBound - 1].timeIntervalSince(times[$1.lowerBound]) }
        let length = seconds < 90 ? "\(Int(seconds.rounded())) s" : "\(Int((seconds / 60).rounded())) min"
        return pieces.count > 1 ? "\(length), with gaps" : "Last \(length)"
    }
}

/// The history under a widget's title, with the value and time under the pointer.
struct HistoryGraph: View {
    let title: String
    let samples: [Sample]
    @State private var pointer: CGFloat?
    private let width = Grid.width - 2 * Grid.margin

    var body: some View {
        if let last = samples.last, let top = samples.map(\.value).max() { graph(last: last, top: top) }
    }

    private func graph(last: Sample, top: Double) -> some View {
        let times = samples.map(\.time), pieces = GraphAxis.pieces(times), positions = GraphAxis.x(pieces, width: width)
        let span = GraphAxis.span(times, pieces), peak = "peak \(percent(top))"
        let hovered = pointer.flatMap { GraphAxis.index(at: $0, in: positions) }
        return VStack(spacing: 2) {
            HStack {
                Text(span)
                Spacer()
                Text(hovered.map { "\(percent(samples[$0].value)) at \(samples[$0].time.formatted(date: .omitted, time: .standard))" } ?? peak)
            }
            .font(.system(size: 10)).foregroundStyle(.secondary)
            Canvas { context, size in
                for mark in [0, 0.5, 1] {
                    let y = min(max(GraphAxis.y(mark, height: size.height), 0.5), size.height - 0.5)
                    context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                                   with: .color(.primary.opacity(0.12)), lineWidth: 1)
                }
                for piece in pieces {
                    var points = piece.map { CGPoint(x: positions[$0], y: GraphAxis.y(samples[$0].value, height: size.height)) }
                    if points.count == 1 { points.append(CGPoint(x: points[0].x + 1, y: points[0].y)) }
                    let ends = [points[points.count - 1].x, points[0].x].map { CGPoint(x: $0, y: size.height) }
                    context.fill(Path { $0.addLines(points + ends) }, with: .color(.accentColor.opacity(0.25)))
                    context.stroke(Path { $0.addLines(points) }, with: .color(.accentColor), lineWidth: 1.2)
                }
                if let hovered {
                    context.stroke(Path { $0.move(to: CGPoint(x: positions[hovered], y: 0)); $0.addLine(to: CGPoint(x: positions[hovered], y: size.height)) },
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
        .accessibilityValue("now \(percent(last.value)), \(peak), \(span.lowercased())")
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
}
