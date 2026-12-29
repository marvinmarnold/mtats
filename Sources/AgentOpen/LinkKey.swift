// SPDX-License-Identifier: MIT
// The key that signs the links of this Mac's own terminal bar. Never log or print it.
import CryptoKit
import Foundation

public enum LinkKey {
    /// The key in the agents folder, made by whichever side needs it first. It is written whole to a file of its
    /// own and then linked into place, which fails when the name is taken: both sides read the one that won.
    public static func load(folder: URL) -> Data? {
        let file = folder.appendingPathComponent("link.key").path
        if let key = read(file) { return key }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = file + "." + UUID().uuidString
        let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { return nil }
        let written = SymmetricKey(size: .bits256).withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        close(descriptor)
        if written == 32 { _ = link(temporary, file) }
        unlink(temporary)
        return read(file)
    }

    /// Only a plain file of this user that nobody else can read.
    private static func read(_ path: String) -> Data? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
              info.st_mode & 0o077 == 0, info.st_size == 32 else { return nil }
        var bytes = [UInt8](repeating: 0, count: 32)
        return Darwin.read(descriptor, &bytes, 32) == 32 ? Data(bytes) : nil
    }
}
