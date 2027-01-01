// SPDX-License-Identifier: MIT
// A short name for the helper, so that `mtats top` can be typed on a phone: a link `mtats` in a folder on PATH.
import Foundation

public enum TopLink {
    public static func places(home: String) -> [String] { ["/opt/homebrew/bin", home + "/.local/bin", home + "/bin"] }

    private static func target(of link: String) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: link) }

    /// Says what it does, or would do without `apply`. A file that is there is never replaced.
    public static func make(to helper: String, path: String, places: [String], apply: Bool) -> String {
        let search = Set(path.split(separator: ":").map(String.init))
        for folder in places where search.contains(folder) {
            let link = folder + "/mtats"
            if target(of: link) == helper { return "command: \(link) is already there" }
            var isFolder: ObjCBool = false
            guard target(of: link) == nil, !FileManager.default.fileExists(atPath: link),
                  FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue,
                  FileManager.default.isWritableFile(atPath: folder) else { continue }
            guard apply else { return "command: \(link) -> \(helper)" }
            guard (try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: helper)) != nil else { continue }
            return "command: `mtats top` is ready (\(link))"
        }
        return "command: no folder on PATH for a short name; run '\(helper)' top"
    }

    /// Removes only a link that points at our helper.
    public static func remove(to helper: String, places: [String]) {
        for folder in places where target(of: folder + "/mtats") == helper {
            try? FileManager.default.removeItem(atPath: folder + "/mtats")
        }
    }
}
