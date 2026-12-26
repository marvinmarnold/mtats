// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit

/// The public IP in Network's dropdown: asked for only from `sample`, when a panel opens, at most once in five minutes.
final class PublicIP {
    /// Asks one service for the address and answers on the main queue.
    typealias Fetch = (String, @escaping (String?) -> Void) -> Void
    /// The next attempt asks the first; after a failed one they change places, so a network that blocks one is served.
    private var services = ["https://api.ipify.org", "https://icanhazip.com"]
    private(set) var address: String?
    private var lastAttempt: Date?
    /// Rises when the lookup is found off, so that an answer still in flight then is dropped.
    private var generation = 0
    private let fetch: Fetch

    init(fetch: @escaping Fetch) { self.fetch = fetch }

    /// With the lookup off, forgets. A failed attempt counts toward the five minutes.
    func update(_ context: SampleContext) {
        if !context.lookupAllowed { (address, lastAttempt, generation) = (nil, nil, generation + 1) }
        guard context.mayFetch, lastAttempt.map({ context.now.timeIntervalSince($0) >= 300 }) ?? true else { return }
        lastAttempt = context.now
        fetch(services[0]) { [weak self, generation] answer in
            if answer == nil { self?.services.reverse() }
            if self?.generation == generation { self?.address = answer }
        }
    }

    /// Pure parsing: a valid response is exactly one IPv4 address, nothing else.
    static func parse(_ body: String) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".")
        return parts.count == 4 && parts.allSatisfy({ UInt8($0) != nil }) ? trimmed : nil
    }

    /// One request and no more, whatever comes of it: nothing else may start one. nil reads "unavailable".
    static func ask(_ service: String, answer: @escaping (String?) -> Void) {
        guard let url = URL(string: service) else { return answer(nil) }
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 5)) { data, response, _ in
            let body = (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
            DispatchQueue.main.async { answer(body.flatMap { parse(String(decoding: $0, as: UTF8.self)) }) }
        }.resume()
    }
}
