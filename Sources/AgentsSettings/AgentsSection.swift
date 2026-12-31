// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

/// What Settings says and offers for what `setup --status` printed.
struct AgentOffer: Equatable {
    var words: String?
    /// The title of the button that sets up.
    var setUp: String?
    var undo = false

    init(status: String) {
        let names = ["claude": "Claude Code", "antigravity": "Antigravity"]
        let tools = status.split(separator: "\n").compactMap { line -> (name: String, state: String, rest: String)? in
            let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count > 1, let name = names[parts[0]] else { return nil }
            return (name, parts[1], parts.count > 2 ? parts[2] : "")
        }.filter { $0.state != "absent" }
        func named(_ state: String) -> String { tools.filter { $0.state == state }.map(\.name).joined(separator: " and ") }
        let on = tools.filter { $0.state == "on" }.count
        if tools.contains(where: { $0.state == "error" }) {
            words = tools.filter { $0.state == "error" }.map(\.rest).joined(separator: "\n")
        } else if tools.isEmpty {
            words = "Claude Code was not found"
        } else if tools.contains(where: { $0.state == "changed" }) {
            (words, setUp, undo) = ("Another status line has replaced it in " + named("changed"), "Set up again", on > 0)
        } else if on == tools.count {
            (words, undo) = ("On", true)
        } else if on > 0 {
            (words, setUp, undo) = ("On in " + named("on"), "Set up the rest", true)
        } else {
            setUp = "Set up"
        }
    }
}

/// The switch for the one summary a day (ADR-0011). The widget reads the same key.
public struct DailySummarySection: View {
    @AppStorage("agentsDailySummary") private var on = true
    public init() {}
    public var body: some View {
        Toggle("Daily summary", isOn: $on).help("One notification at 9:00 about which projects used the most tokens yesterday.")
    }
}

/// The rows of the mAgents page. Nothing of it runs until it was added.
public struct AgentsSection: View {
    let added: Bool
    let setAdded: (Bool) -> Void
    @State private var offer: AgentOffer?
    @State private var failure: String?
    @State private var asking = false
    @State private var offering = false
    @State private var busy = false
    public init(added: Bool, setAdded: @escaping (Bool) -> Void) { (self.added, self.setAdded) = (added, setAdded) }

    public var body: some View {
        Group {
            HStack(spacing: 8) {
                Image(systemName: "terminal").frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("mAgents")
                    Text("Your coding agents, in the menu bar.").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button(added ? "Remove" : "Add") {
                    if added {
                        setAdded(false)
                        act(["setup", "--undo"])
                    } else {
                        setAdded(true)
                        offering = true
                        act(nil)
                    }
                }.disabled(busy).accessibilityLabel(added ? "Remove mAgents" : "Add mAgents")
            }
            .alert("Set up the terminal bar?", isPresented: $asking) {
                Button("Set up") { act(["setup", "--yes", "--wrap"]) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This adds a status line to the settings of Claude Code, and of Antigravity if you have it. Claude Code then runs a small mtats helper every 5 seconds in each open session. Your own status line stays above it. Undo puts it back.")
            }
            .onAppear { if added { act(nil) } }
            // The window is kept, so it asks again each time it comes to the front.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
                if added, ($0.object as? NSWindow)?.title == "mtats Settings" { act(nil) }
            }
            if added {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Terminal bar and weekly limit")
                        ForEach([offer?.words, failure].compactMap { $0 }, id: \.self) {
                            Text($0).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if offer == nil || offer?.setUp != nil {
                        Button(offer?.setUp ?? "Set up") { asking = true }.disabled(offer == nil)
                    }
                    if offer?.undo == true { Button("Undo") { act(["setup", "--undo"]) } }
                }.disabled(busy || !AgentHelper.isRealApp)
            } else if let failure {
                Text(failure).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    /// Does what a button asked for, if any, then asks how things stand. All of it off the main thread.
    private func act(_ arguments: [String]?) {
        guard !busy, AgentHelper.isRealApp else { return }
        busy = true
        if arguments != nil { failure = nil }
        DispatchQueue.global(qos: .userInitiated).async {
            let done = arguments.map(AgentHelper.run)
            let status = AgentHelper.run(["setup", "--status"])
            DispatchQueue.main.async {
                if let done, !done.ok { failure = done.words }
                if status.ok { offer = AgentOffer(status: status.words) } else { failure = status.words }
                if offering { (offering, asking) = (false, AgentHelper.isRealApp && offer?.setUp != nil) }
                busy = false
            }
        }
    }
}
