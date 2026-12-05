import Foundation

/// Host keys the user accepted in DualPane, kept in our own `known_hosts`-format file
/// (`~/Library/Application Support/DualPane/known_hosts`). Public keys are not secrets.
/// The user's `~/.ssh/known_hosts` is only read, never written.
public actor TrustedHostKeyStore {
    private let fileURL: URL
    private let systemFiles: [URL]

    /// Creates a store. `systemFiles` are read-only extra sources, normally `~/.ssh/known_hosts`.
    public init(fileURL: URL, systemFiles: [URL]) {
        self.fileURL = fileURL
        self.systemFiles = systemFiles
    }

    /// The default files.
    public static func defaultStore() throws -> TrustedHostKeyStore {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let home = URL(filePath: NSHomeDirectory())
        return TrustedHostKeyStore(
            fileURL: support.appending(path: "DualPane/known_hosts"),
            systemFiles: [home.appending(path: ".ssh/known_hosts")]
        )
    }

    /// Checks a server key against our file and the system files.
    public func status(of key: HostKey, host: String, port: Int) -> HostKeyStatus {
        let files = ([fileURL] + systemFiles).map(KnownHosts.init(contentsOf:))
        return KnownHosts.status(of: key, host: host, port: port, in: files)
    }

    /// Saves `key` for `host:port`, replacing keys we saved for it before
    /// (after the user accepted a changed key).
    public func trust(_ key: HostKey, host: String, port: Int) throws {
        let name = KnownHosts.lookupName(host: host, port: port)
        let existing = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        var lines = existing.split(whereSeparator: \.isNewline).map(String.init).filter { line in
            guard let entry = KnownHosts(text: line).entries.first else { return true }
            return !entry.matches(name)
        }
        lines.append("\(name) \(key.openSSHString)")
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: fileURL, options: [.atomic])
        } catch {
            throw ConnectionsError.unwritableStore(underlying: error)
        }
    }
}
