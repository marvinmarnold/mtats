// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit

/// The public IP in Network's dropdown: asked for only from `sample`, when a panel opens, at most once in five minutes.
final class PublicIP {
    /// Asks for the address and answers on the main queue.
    typealias Fetch = (@escaping (String?) -> Void) -> Void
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
        fetch { [weak self, generation] answer in
            if self?.generation == generation { self?.address = answer }
        }
    }

    /// Pure parsing: a valid response is exactly one IPv4 address, nothing else.
    static func parse(_ body: String) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".")
        return parts.count == 4 && parts.allSatisfy({ UInt8($0) != nil }) ? trimmed : nil
    }

    /// Tries each service in turn and answers nil if all fail: offline or blocked reads "unavailable".
    static func ask(_ services: [String] = ["https://api.ipify.org", "https://icanhazip.com"], answer: @escaping (String?) -> Void) {
        guard let service = services.first, let url = URL(string: service) else { return DispatchQueue.main.async { answer(nil) } }
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 5)) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200, let found = data.flatMap({ parse(String(decoding: $0, as: UTF8.self)) }) {
                DispatchQueue.main.async { answer(found) }
            } else {
                ask(Array(services.dropFirst()), answer: answer)
            }
        }.resume()
    }
}
