// SPDX-License-Identifier: MIT
// What the last 14 days of the mod's usage lines say about cost. Nothing is asked of a network or a model.
import Foundation

public struct Insight: Equatable {
    public let label, value: String
}

public enum Insights {
    /// The fewest turns or sessions a figure stands on.
    static let least = 30

    struct Turn {
        var at = 0.0, session = "", model = ""
        var input = 0.0, output = 0.0, written = 0.0, hour = 0.0, read = 0.0
        var kind: String?, committed = false

        init?(_ line: Data) {
            guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let session = o["s"] as? String, let model = o["m"] as? String, !session.isEmpty, !model.isEmpty else { return nil }
            func count(_ key: String) -> Double {
                let n = (o[key] as? NSNumber)?.doubleValue ?? 0
                return n >= 0 && n <= 1e12 ? n : 0
            }
            (self.session, self.model, at, kind) = (session, model, count("t"), o["a"] as? String)
            (input, output, written, read) = (count("i"), count("o"), count("w"), count("r"))
            (hour, committed) = (min(count("h"), written), count("ok") == 1)
        }

        var cost: Double? { cost(as: model) }
        func cost(as model: String) -> Double? {
            ModelPrice.of(model, prompt: input + written + read).map { p in
                (input * p.input + output * p.output + read * p.cacheRead + (written - hour) * p.cacheWrite + hour * p.cacheWrite1h) / 1e6
            }
        }
    }

    /// The items of the last reading, kept while no day file has changed.
    public struct Cache {
        var stamp = "", items: [Insight] = []
        public init() {}
    }

    /// `roles` is the person's own file, if any: `{"roles": {"<helper type>": "<model ID>"}}`.
    public static func read(folder: URL, cache: inout Cache, now: Date,
                            roles: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/mtats/roles.json")) -> [Insight] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.wholeMatch(of: #/usage-[0-9]{4}-[0-9]{2}-[0-9]{2}\.jsonl/#) != nil }.sorted().suffix(15)
        // Only ordinary files of a sane size: opening a pipe would never return.
        func file(_ url: URL) -> (URL, String)? {
            guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  v.isRegularFile == true, let size = v.fileSize, size <= 1 << 22 else { return nil }
            return (url, "\(url.lastPathComponent) \(size) \(v.contentModificationDate?.timeIntervalSince1970 ?? 0)")
        }
        let files = names.compactMap { file(folder.appendingPathComponent($0)) }, table = file(roles)
        // The hour too: the windows move even where no file does.
        let stamp = "\(Int(now.timeIntervalSince1970 / 3600))\n" + (files + [table].compactMap { $0 }).map(\.1).joined(separator: "\n")
        if stamp == cache.stamp { return cache.items }
        var turns: [Turn] = []
        for (url, _) in files {
            autoreleasepool {
                turns += ((try? Data(contentsOf: url)) ?? Data()).split(separator: UInt8(ascii: "\n")).compactMap { Turn(Data($0)) }
            }
        }
        cache = Cache()
        let object = table.flatMap { try? JSONSerialization.jsonObject(with: Data(contentsOf: $0.0)) } as? [String: Any]
        (cache.stamp, cache.items) = (stamp, of(turns, now: now.timeIntervalSince1970, roles: object?["roles"] as? [String: String] ?? [:]))
        return cache.items
    }

    /// Nothing at all where fewer than two things can be said.
    static func of(_ all: [Turn], now: Double, roles: [String: String] = [:]) -> [Insight] {
        let turns = all.filter { $0.at > now - 14 * 86400 && $0.at <= now }
        let items = [cacheShare(turns), sessionCost(turns), roleCost(turns), kinds(turns), commits(turns),
                     turnsPerCommit(turns), trend(turns, now: now),
                     offRole(turns, roles: roles)].compactMap { $0 }
        return items.count < 2 ? [] : items
    }

    private static func percent(_ part: Double, _ whole: Double) -> String { String(format: "%.0f%%", 100 * part / whole) }

    /// "claude-sonnet-5-6" as "Sonnet 5.6".
    static func name(_ model: String) -> String {
        let parts = model.replacing(#/-[0-9]{8}$/#, with: "").split(separator: "-").drop { $0 == "claude" }
        guard let first = parts.first else { return model }
        return "\(first.capitalized) \(parts.dropFirst().joined(separator: "."))"
    }

    private static func cacheShare(_ turns: [Turn]) -> Insight? {
        let models = Dictionary(grouping: turns, by: \.model).filter { $0.value.count >= least }
            .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.prefix(2)
        let shares = models.compactMap { model, turns -> String? in
            let read = turns.reduce(0) { $0 + $1.read }, whole = turns.reduce(0) { $0 + $1.read + $1.written + $1.input }
            return whole > 0 ? "\(name(model)) \(percent(read, whole))" : nil
        }
        return shares.isEmpty ? nil : Insight(label: "Read from cache", value: shares.joined(separator: ", "))
    }

    /// A session is quick up to 3 turns, medium up to 10, deep beyond. One with a model of unknown price is left out.
    private static func sessionCost(_ turns: [Turn]) -> Insight? {
        var buckets: [[Double]] = [[], [], []]
        for session in Dictionary(grouping: turns, by: \.session).values {
            let costs = session.compactMap(\.cost)
            guard costs.count == session.count else { continue }
            buckets[session.count <= 3 ? 0 : session.count <= 10 ? 1 : 2].append(costs.reduce(0, +))
        }
        let said = zip(["quick", "medium", "deep"], buckets).filter { $1.count >= least }.map { size, costs in
            String(format: "%@ $%.2f", size, costs.reduce(0, +) / Double(costs.count))
        }
        return said.isEmpty ? nil : Insight(label: "Est. per session", value: said.joined(separator: ", "))
    }

    private static func kinds(_ turns: [Turn]) -> Insight? {
        let known = turns.compactMap(\.kind)
        guard known.count >= least else { return nil }
        let top = Dictionary(known.map { ($0, 1) }, uniquingKeysWith: +).sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(2)
        return Insight(label: "Helper turns", value: top.map { "\($0.key) \(percent(Double($0.value), Double(known.count)))" }.joined(separator: ", ")
                       + " of \(known.count)")
    }

    private static func commits(_ turns: [Turn]) -> Insight? {
        let committed = Set(turns.filter(\.committed).map(\.session))
        guard !committed.isEmpty else { return nil }
        var sessions: [String: Set<String>] = [:]
        for turn in turns { if let kind = turn.kind { sessions[kind, default: []].insert(turn.session) } }
        let said = sessions.filter { $0.value.count >= least }.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.prefix(2)
            .map { "\($0.key) \(percent(Double($0.value.intersection(committed).count), Double($0.value.count))) of \($0.value.count)" }
        return said.isEmpty ? nil : Insight(label: "Sessions with a commit", value: said.joined(separator: ", "))
    }

    /// The model used most in the last 7 days, against the 7 days before; both must be whole and large enough.
    private static func trend(_ turns: [Turn], now: Double) -> Insight? {
        let recent = turns.filter { $0.at > now - 7 * 86400 }, before = turns.filter { $0.at <= now - 7 * 86400 }
        guard recent.count >= least, before.count >= least, before.contains(where: { $0.at <= now - 13 * 86400 }),
              let top = Dictionary(recent.map { ($0.model, 1) }, uniquingKeysWith: +).max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return nil }
        let was = before.filter { $0.model == top.key }.count
        return Insight(label: "This week", value: "\(name(top.key)) \(percent(Double(top.value), Double(recent.count))) of turns, "
                       + "\(percent(Double(was), Double(before.count))) the week before")
    }

    /// Estimated cost by helper role. Only turns with known cost and a role are counted.
    private static func roleCost(_ turns: [Turn]) -> Insight? {
        var roles: [String: Double] = [:]
        for turn in turns {
            guard let kind = turn.kind, let cost = turn.cost else { continue }
            roles[kind, default: 0] += cost
        }
        let top = roles.filter { $0.value >= 0.01 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(3)
        guard top.count >= 2 else { return nil }
        let total = top.reduce(0) { $0 + $1.value }
        return Insight(label: "Est. cost by role", value: top.map { String(format: "%@ $%.2f", $0.key, $0.value) }.joined(separator: ", ")
                       + String(format: " of $%.2f", total))
    }

    /// Helper turns on a dearer model than the role file names, from 15 on: the type and model with the most to save.
    private static func offRole(_ turns: [Turn], roles: [String: String]) -> Insight? {
        var found: [String: (turns: Int, over: Double)] = [:]
        for turn in turns {
            guard let kind = turn.kind, let named = roles[kind], let was = turn.cost, let would = turn.cost(as: named), was > would else { continue }
            let key = "\(kind) on \(name(turn.model))"
            found[key] = ((found[key]?.turns ?? 0) + 1, (found[key]?.over ?? 0) + was - would)
        }
        return found.filter { $0.value.turns >= 15 && $0.value.over >= 0.01 }.max { ($0.value.over, $1.key) < ($1.value.over, $0.key) }.map {
            Insight(label: "Above its role's model", value: String(format: "%@, %d turns, est. $%.2f over", $0.key, $0.value.turns, $0.value.over))
        }
    }

    /// Average turns in sessions that made a commit, showing review loop depth.
    private static func turnsPerCommit(_ turns: [Turn]) -> Insight? {
        let sessions = Dictionary(grouping: turns, by: \.session)
        let committed = sessions.filter { $0.value.contains(where: \.committed) }
        guard committed.count >= least else { return nil }
        let avg = Double(committed.values.reduce(0) { $0 + $1.count }) / Double(committed.count)
        return Insight(label: "Committing session", value: String(format: "%.1f turns avg, %d sessions", avg, committed.count))
    }
}
