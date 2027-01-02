// SPDX-License-Identifier: MIT
/// List prices in USD per million tokens, as published on 2027-01-01. Estimates only, never a bill.
public struct ModelPrice: Equatable {
    public let input, output, cacheRead: Double
    public var cacheWrite: Double { 1.25 * input }
    public var cacheWrite1h: Double { 2 * input }

    private static let table: [String: (Double, Double, Double)] = [
        "claude-fable-5-2": (8, 40, 0.2), "claude-fable-5-1": (10, 50, 0.25), "claude-fable-5": (10, 50, 1),
        "claude-opus-5-6": (4, 20, 0.2), "claude-opus-5-5": (4, 20, 0.2), "claude-opus-5": (5, 25, 0.5),
        "claude-opus-4-8": (5, 25, 0.5), "claude-opus-4-7": (5, 25, 0.5), "claude-opus-4-6": (5, 25, 0.5), "claude-opus-4-5": (5, 25, 0.5),
        "claude-sonnet-5-6": (2, 10, 0.1), "claude-sonnet-5-5": (2, 10, 0.1), "claude-sonnet-5": (2, 10, 0.2),
        "claude-sonnet-4-6": (3, 15, 0.3), "claude-sonnet-4-5": (3, 15, 0.3),
        "claude-haiku-5-5": (0.1, 0.5, 0.01), "claude-haiku-4-5": (1, 5, 0.1),
    ]

    /// Nil for a model not in the table, so that nothing is ever priced by guess. A date after the name is ignored.
    public static func of(_ model: String, prompt: Double = 0) -> ModelPrice? {
        let name = model.replacing(#/-[0-9]{8}$/#, with: "")
        guard var p = table[name] else { return nil }
        // This one is priced by the length of the whole prompt.
        if name == "claude-haiku-5-5", prompt > 100_000 { p = (0.5, 2.5, 0.05) }
        return ModelPrice(input: p.0, output: p.1, cacheRead: p.2)
    }
}
