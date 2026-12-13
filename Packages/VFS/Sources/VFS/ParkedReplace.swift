import Core
import os

/// Runs `operation` in a task of its own, so cancelling the caller doesn't reach it.
///
/// For the steps that put things right after a cancel: a network provider aborts any request made
/// from a cancelled task.
public func ignoringCancellation<Value: Sendable>(
    _ operation: @escaping @Sendable () async throws -> Value
) async throws -> Value {
    try await Task { try await operation() }.value
}

/// Replaces an item on a file system whose rename won't replace: the old item is parked under a
/// hidden name, the new one is put in its place, and only then is the old one deleted.
///
/// After an error or a cancel the old item gets its name back. It stays under the hidden name only
/// if the file system can't be reached any more, or if it is the delete at the end that fails.
public struct ParkedReplace: Sendable {
    /// What is being replaced.
    public let destination: VFSPath
    /// Where the old item waits: an unused hidden name next to ``destination``.
    public let parked: VFSPath

    private static let logger = Logger(subsystem: "app.dualpane", category: "vfs.replace")

    /// Describes a replace of `destination` that parks the old item at `parked`.
    public init(destination: VFSPath, parked: VFSPath) {
        self.destination = destination
        self.parked = parked
    }

    /// Parks the old item, runs `fill`, deletes the old item.
    ///
    /// Parking, putting back and deleting can't be cancelled. `fill` can.
    ///
    /// - Parameters:
    ///   - rename: renames an item without replacing anything.
    ///   - discard: deletes the parked item. A failure here is ignored: the new one is in place.
    ///   - completed: asked after `fill` failed (or parking did): returns `true` if the new item is
    ///     in place after all, so the replace counts as done. Otherwise it may first remove what
    ///     `fill` left half-made at ``destination``; then the old item is put back.
    ///   - fill: puts the new item at ``destination``.
    public func run(
        rename: @escaping @Sendable (VFSPath, VFSPath) async throws -> Void,
        discard: @escaping @Sendable (VFSPath) async throws -> Void,
        completed: @escaping @Sendable () async throws -> Bool,
        fill: @Sendable () async throws -> Void
    ) async throws {
        let (destination, parked) = (destination, parked)
        do {
            // A rename abandoned half-way may still be carried out afterwards, so wait for it.
            try await ignoringCancellation { try await rename(destination, parked) }
            try Task.checkCancellation()
            try await fill()
        } catch {
            let isDone = try await ignoringCancellation {
                if await (try? completed()) == true {
                    return true
                }
                do {
                    try await rename(parked, destination)
                } catch let failure {
                    // Also the normal outcome when parking never happened.
                    Self.logger.notice("Nothing was renamed back: \(failure.localizedDescription, privacy: .private)")
                }
                return false
            }
            if !isDone {
                throw error
            }
        }
        try? await ignoringCancellation { try await discard(parked) }
    }

    /// For a `fill` that is one rename of `source`: whether it happened although it reported an
    /// error (its answer was lost). Throws when the file system can't be asked.
    public func renamed(
        from source: VFSPath,
        exists: @Sendable (VFSPath) async throws -> Bool
    ) async throws -> Bool {
        // Without the old item parked, what is at `destination` is the old item itself.
        guard try await exists(parked), try await exists(destination) else { return false }
        return try await !exists(source)
    }
}

public extension FileSystemProvider {
    /// Whether something is at `path`. Throws when that can't be told (lost connection, no access).
    func exists(_ path: VFSPath) async throws -> Bool {
        do {
            _ = try await stat(path)
            return true
        } catch VFSError.notFound {
            return false
        }
    }
}
