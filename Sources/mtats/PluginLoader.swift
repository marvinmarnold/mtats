// SPDX-License-Identifier: MIT
import Combine
import Foundation
import MTatsPluginKit

public final class PluginLoader: ObservableObject {
    /// Why each rejected plugin was skipped, shown in Settings: a GUI app has no terminal to print to.
    public var diagnosticMessages: [String] { diagnosticsByBundle.keys.sorted().compactMap { diagnosticsByBundle[$0] } }

    /// By bundle filename, so that a repeated `loadAll` replaces a reason and piles none up.
    @Published private var diagnosticsByBundle: [String: String] = [:]

    /// Bundles that passed the signature and version checks in this run. Each is handled once, so that
    /// `loadAll` neither loads nor asks twice; a decline holds until the next launch.
    private var handledBundlePaths: Set<String> = []

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public static func isAPIVersionCompatible(infoDictionary: [String: Any]) -> Bool {
        infoDictionary["MTatsPluginAPIVersion"] as? Int == pluginAPIVersion
    }

    public func hasValidSignature(bundlePath: URL) -> Bool {
        staticCode(bundlePath).map { SecStaticCodeCheckValidity($0, [], nil) == errSecSuccess } ?? false
    }

    private func staticCode(_ bundlePath: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        return SecStaticCodeCreateWithPath(bundlePath as CFURL, [], &code) == errSecSuccess ? code : nil
    }

    /// The third-party warning is shown once ever, not once a run, so it is persisted.
    public func hasWarnedAboutThirdPartyPlugin(identifier: String) -> Bool {
        defaults.bool(forKey: "thirdPartyPluginWarned.\(identifier)")
    }

    public func markWarnedAboutThirdPartyPlugin(identifier: String) {
        defaults.set(true, forKey: "thirdPartyPluginWarned.\(identifier)")
    }

    /// The signing certificate's common name. An ad-hoc signature has none, and no verified identity:
    /// anyone can sign anything that way, which the text says.
    public func signingIdentity(bundlePath: URL) -> String {
        guard let info = signingInformation(bundlePath: bundlePath) else { return "unknown" }
        if let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
           let firstCertificate = certificates.first,
           let summary = SecCertificateCopySubjectSummary(firstCertificate) as String? {
            return summary
        }
        return "unsigned (ad-hoc) — identity not verified"
    }

    /// The hash of the signed code, the key of the one-time warning. A plugin chooses its own
    /// CFBundleIdentifier, so another signer could reuse an approved one and skip the warning.
    public func codeUniqueIdentifier(bundlePath: URL) -> String? {
        guard let info = signingInformation(bundlePath: bundlePath),
              let unique = info[kSecCodeInfoUnique as String] as? Data else { return nil }
        return unique.map { String(format: "%02x", $0) }.joined()
    }

    private func signingInformation(bundlePath: URL) -> [String: Any]? {
        var information: CFDictionary?
        guard let code = staticCode(bundlePath),
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess else { return nil }
        return information as? [String: Any]
    }

    /// Without a user directory only the built-in widgets load.
    public func loadAll(builtInDirectory: URL, userDirectory: URL?, warnBeforeFirstThirdPartyLoad: (String) -> Bool = { _ in true }) -> [MTatsWidget] {
        func widgets(in directory: URL, isThirdParty: Bool) -> [MTatsWidget] {
            bundles(in: directory).flatMap {
                load(bundleAt: $0, isThirdParty: isThirdParty, warnBeforeFirstThirdPartyLoad: warnBeforeFirstThirdPartyLoad)
            }
        }
        let builtIn = widgets(in: builtInDirectory, isThirdParty: false)
        guard let userDirectory else { return builtIn }
        // Made on a fresh install, so that a person has a place to put a bundle.
        try? FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        return builtIn + widgets(in: userDirectory, isThirdParty: true)
    }

    /// Sorted, because contentsOfDirectory's order is unspecified and it becomes menu-bar order.
    private func bundles(in directory: URL) -> [URL] {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return entries.filter { $0.pathExtension == "bundle" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// `warnBeforeFirstThirdPartyLoad` returns whether to proceed.
    private func load(bundleAt path: URL, isThirdParty: Bool, warnBeforeFirstThirdPartyLoad: (String) -> Bool) -> [MTatsWidget] {
        let name = path.lastPathComponent
        guard !handledBundlePaths.contains(path.path) else { return [] }
        guard hasValidSignature(bundlePath: path) else {
            diagnosticsByBundle[name] = "Skipped \(name): invalid or missing signature"
            return []
        }
        guard let bundle = Bundle(url: path), let info = bundle.infoDictionary,
              Self.isAPIVersionCompatible(infoDictionary: info) else {
            diagnosticsByBundle[name] = "Skipped \(name): incompatible or unreadable plugin API version"
            return []
        }
        handledBundlePaths.insert(path.path)
        if isThirdParty {
            // Keyed on the code's hash (see codeUniqueIdentifier). The identifier is only a fallback for signing
            // information that cannot be read, which hasValidSignature above has ruled out.
            let warnKey = codeUniqueIdentifier(bundlePath: path) ?? (info["CFBundleIdentifier"] as? String) ?? name
            if !hasWarnedAboutThirdPartyPlugin(identifier: warnKey) {
                guard warnBeforeFirstThirdPartyLoad(signingIdentity(bundlePath: path)) else {
                    diagnosticsByBundle[name] = "Skipped \(name): declined at the third-party load warning"
                    return []
                }
                markWarnedAboutThirdPartyPlugin(identifier: warnKey)
            }
        }
        guard bundle.load(), let principal = bundle.principalClass as? PluginEntry.Type else {
            diagnosticsByBundle[name] = "Skipped \(name): failed to load or find PluginEntry"
            return []
        }
        diagnosticsByBundle[name] = nil
        return principal.makeWidgets()
    }
}
