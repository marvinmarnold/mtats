// SPDX-License-Identifier: MIT
// Which session used how many points of the weekly limit. The account reports one whole percent; each session
// reports its own running cost. A rise of the percent is split over the sessions by how much their cost rose
// since the rise before it.
//
// What this can get wrong:
// - The percent is whole, so up to one point of each window is never split (`unsplit`).
// - It assumes cost and limit move together. The provider does not publish how it weighs models.
// - Use that no status line reports (another device, the web, a session with no status line that nobody watched)
//   lands on the sessions that did report. A session's figure is therefore an upper bound.
// - A session that reports late has its cost counted in a later rise, which moves points between sessions.
import Foundation

public struct LimitShares: Equatable, Sendable {
    /// Points given to each session, by owner. No entry means not known, never zero.
    public var points: [String: Double] = [:]
    /// Points that rose and belong to no session that reported.
    public var other = 0.0
    /// Sessions with cost since the last rise: under a point between them, not split yet.
    public var unsplit: Set<String> = []
}

public enum LimitShare {
    /// Rises split without a doubt before their price can judge a doubtful one.
    static let ratesNeeded = 5

    public static func split(_ readings: [UsageReading]) -> LimitShares {
        var out = LimitShares()
        var lastCost: [String: Double] = [:], lastTokens: [String: Int] = [:]
        var cost: [String: Double] = [:], tokens: [String: Double] = [:]
        var costMissing = false, unmetered = false
        var window: Double?, high = 0.0
        var rates: [Double] = [] // dollars for one point

        func clear() { (cost, tokens, costMissing, unmetered) = ([:], [:], false, false) }

        for r in readings.sorted(by: { $0.at < $1.at }) {
            if r.unmetered == true { unmetered = true; continue }
            // A counter seen for the first time is only a baseline. One that fell has started again from zero.
            var spent = false
            if let c = r.costUSD {
                if let before = lastCost[r.sessionID], c != before {
                    cost[r.owner, default: 0] += c > before ? c - before : c
                    spent = true
                }
                lastCost[r.sessionID] = c
            }
            if let t = r.tokens {
                if let before = lastTokens[r.sessionID], t != before {
                    tokens[r.owner, default: 0] += Double(t > before ? t - before : t)
                    spent = true
                }
                lastTokens[r.sessionID] = t
            }
            if spent, r.costUSD == nil { costMissing = true }

            // None, of a window that is over, or an old figure sent again.
            guard let percent = r.weeklyPercent, let resets = r.resetsAt, resets > r.at, r.limitAt.map({ $0 == r.at }) ?? true else { continue }
            guard let current = window else { (window, high) = (resets, percent); clear(); continue }
            if resets < current - 3600 { continue } // an idle session still shows the window before
            if resets > current + 3600 { // reset: what was not split is lost, and the new figure is the baseline
                out.other += percent
                (window, high) = (resets, percent)
                clear()
                continue
            }
            // The figure can really fall. From a log that does not say what is fresh, a lower one is an older one.
            if percent < high, r.limitAt != nil { high = percent }
            guard percent > high else { continue }
            let rise = percent - high
            high = percent
            // Cost compares sessions best; tokens stand in for all of them when one has no cost.
            let weights = costMissing ? tokens : cost
            let total = weights.values.reduce(0, +)
            var given = 0.0
            if total > 0 {
                given = rise
                if unmetered {
                    // A session nobody reports for was busy too. The reporting ones get at most what their cost
                    // buys at the usual price, and nothing when there is no usual price yet.
                    let dollars = cost.values.reduce(0, +)
                    given = costMissing || rates.count < ratesNeeded ? 0 : min(rise, dollars / rates.sorted()[rates.count / 2])
                } else if !costMissing {
                    rates.append(total / rise)
                }
                if given > 0 { for (owner, w) in weights { out.points[owner, default: 0] += given * w / total } }
            }
            out.other += rise - given
            clear()
        }
        out.unsplit = Set(cost.keys).union(tokens.keys)
        return out
    }
}
