// SPDX-License-Identifier: MIT
import Foundation

public final class NetworkMetricsSource: ObservableObject {
    @Published public internal(set) var latest: NetworkSnapshot?
    @Published public private(set) var publicIPLookupEnabled = true

    private var timer: Timer?
    private var publicIPTimer: Timer?
    private var previousCounters: [InterfaceCounters]?
    private var previousTimestamp: Date?
    private var currentPublicIP: String?
    private var isFetchingPublicIP = false

    public init() {}
    static func combined(_ perInterface: [String: (rx: Double, tx: Double)]) -> [String: Double] { perInterface.mapValues { $0.rx + $0.tx } }

    /// Restarting at a new interval only restarts sampling — the public-IP timer keeps its
    /// 5-minute cadence (spec §5) instead of re-hitting the service on every settings change.
    public func start(interval: TimeInterval = 1.0) {
        stopSampling()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
        tick()
        if publicIPTimer == nil { restartPublicIPTimerIfEnabled() }
    }

    public func stop() {
        stopSampling()
        publicIPTimer?.invalidate(); publicIPTimer = nil
    }

    private func stopSampling() {
        timer?.invalidate(); timer = nil
        previousCounters = nil
        previousTimestamp = nil
    }

    public func refreshPublicIPNow() {
        guard publicIPLookupEnabled else { return }
        fetchPublicIP()
    }

    /// spec §6: public-IP lookup is a privacy-relevant external call and must be
    /// independently toggleable. Reflected immediately: turning it off cancels any pending
    /// timer; turning it on restarts it and fetches right away.
    public func setPublicIPLookupEnabled(_ enabled: Bool) {
        // The Host re-applies this on every settings change; only an actual change may
        // trigger a lookup.
        guard enabled != publicIPLookupEnabled else { return }
        publicIPLookupEnabled = enabled
        if enabled {
            restartPublicIPTimerIfEnabled()
        } else {
            publicIPTimer?.invalidate()
            publicIPTimer = nil
            // Drop any IP already shown — leaving it displayed after the user turns the
            // lookup off defeats the point of a privacy toggle.
            currentPublicIP = nil
            if let existing = latest {
                latest = NetworkSnapshot(rxBytesPerSec: existing.rxBytesPerSec, txBytesPerSec: existing.txBytesPerSec, perInterface: existing.perInterface, localIPv4: existing.localIPv4, publicIP: nil)
            }
        }
    }

    private func restartPublicIPTimerIfEnabled() {
        guard publicIPLookupEnabled, timer != nil else { return }
        publicIPTimer?.invalidate()
        publicIPTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.fetchPublicIP() }
        RunLoop.main.add(publicIPTimer!, forMode: .common)
        fetchPublicIP()
    }

    private func tick() {
        let (localIP, counters) = IPAddressParser.readCurrentState()
        let now = Date()
        if let prevCounters = previousCounters, let prevTime = previousTimestamp {
            let result = ThroughputCalculator.throughput(previous: prevCounters, current: counters, elapsed: now.timeIntervalSince(prevTime))
            let perInterface = Self.combined(result.perInterface)
            latest = NetworkSnapshot(rxBytesPerSec: result.rxBytesPerSec, txBytesPerSec: result.txBytesPerSec, perInterface: perInterface, localIPv4: localIP, publicIP: currentPublicIP)
        }
        previousCounters = counters
        previousTimestamp = now
    }

    private func fetchPublicIP() {
        // Review Focus: disabling the widget mid-flight must not deliver a result into a
        // torn-down source. Guard with a simple flag checked after the await.
        guard !isFetchingPublicIP else { return }
        isFetchingPublicIP = true
        // @MainActor on the task itself (not just a hop after the await) ensures every
        // mutation below — including this closure's own captures — runs on the main actor,
        // since `latest`/`currentPublicIP` are @Published and observed by SwiftUI views.
        Task { @MainActor [weak self] in
            let ip = await PublicIPFetcher.fetch()
            guard let self else { return }
            self.isFetchingPublicIP = false
            guard self.timer != nil else { return } // stop() was called while this was in flight
            guard self.publicIPLookupEnabled else { return } // disabled while this was in flight
            self.currentPublicIP = ip
            if let existing = self.latest {
                self.latest = NetworkSnapshot(rxBytesPerSec: existing.rxBytesPerSec, txBytesPerSec: existing.txBytesPerSec, perInterface: existing.perInterface, localIPv4: existing.localIPv4, publicIP: ip)
            }
        }
    }
}
