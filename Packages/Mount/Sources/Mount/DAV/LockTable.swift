import Core
import Foundation

/// WebDAV write locks, in memory only.
///
/// The system client refuses to open files for writing on a server without `LOCK` (it would mount
/// read-only), so the server hands out exclusive locks. They are bookkeeping, not enforcement: the
/// mount has exactly one client (this Mac's WebDAV agent), and other DualPane panes write through
/// the provider, not through the server (ADR 0017).
actor LockTable {
    /// One granted lock.
    struct Lock: Sendable, Equatable {
        let token: String
        let path: VFSPath
        let timeout: Int
        let isDeep: Bool
        var expires: Date
    }

    static let defaultTimeout = 600
    static let maxTimeout = 3600

    private var locks: [String: Lock] = [:]

    /// Grants a new lock on `path`.
    func lock(_ path: VFSPath, timeout: Int, isDeep: Bool) -> Lock {
        removeExpired()
        let token = "opaquelocktoken:" + UUID().uuidString.lowercased()
        let lock = Lock(
            token: token, path: path, timeout: timeout, isDeep: isDeep,
            expires: Date().addingTimeInterval(TimeInterval(timeout))
        )
        locks[token] = lock
        return lock
    }

    /// Extends the lock with `token`, if it exists and is on `path`.
    func refresh(_ token: String, on path: VFSPath, timeout: Int) -> Lock? {
        removeExpired()
        guard var lock = locks[token], lock.path == path else { return nil }
        lock.expires = Date().addingTimeInterval(TimeInterval(timeout))
        locks[token] = Lock(token: token, path: path, timeout: timeout, isDeep: lock.isDeep, expires: lock.expires)
        return locks[token]
    }

    /// Releases a lock. Unknown tokens are ignored: the client's view is "unlocked" either way.
    func unlock(_ token: String) {
        locks[token] = nil
    }

    /// Drops the locks on `path` and below (after a delete or a move).
    func forget(_ path: VFSPath) {
        locks = locks.filter { !$0.value.path.hasPrefix(path) }
    }

    /// Whether no lock is live (for tests).
    var isEmpty: Bool {
        removeExpired()
        return locks.isEmpty
    }

    private func removeExpired() {
        let now = Date()
        locks = locks.filter { $0.value.expires > now }
    }

    /// The `Timeout` header's value in seconds (`Second-600`, `Infinite`), capped.
    nonisolated static func timeout(from header: String?) -> Int {
        guard let header else { return defaultTimeout }
        for part in header.split(separator: ",") {
            let value = part.trimmingCharacters(in: .whitespaces)
            if value.lowercased() == "infinite" {
                return maxTimeout
            }
            if value.lowercased().hasPrefix("second-"), let seconds = Int(value.dropFirst(7)), seconds > 0 {
                return min(seconds, maxTimeout)
            }
        }
        return defaultTimeout
    }

    /// The first lock token in an `If` header, e.g. `(<opaquelocktoken:…>)`.
    nonisolated static func token(fromIf header: String?) -> String? {
        guard let header, let start = header.range(of: "<opaquelocktoken:") else { return nil }
        let rest = header[start.lowerBound...].dropFirst()
        guard let end = rest.firstIndex(of: ">") else { return nil }
        return String(rest[..<end])
    }
}
