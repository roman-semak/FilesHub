import Foundation
import NetFS
import os

/// A mounted share.
public struct SMBMount: Sendable, Hashable {
    /// Where the share is mounted, e.g. `/Volumes/Public`.
    public let point: URL
    /// `false` when the share was already mounted (by Finder, or another DualPane window):
    /// then disconnecting must not unmount it under its other users.
    public let ownedByUs: Bool

    /// Creates a mount.
    public init(point: URL, ownedByUs: Bool) {
        self.point = point
        self.ownedByUs = ownedByUs
    }
}

/// Why a mount failed.
public enum SMBMountError: Error, Sendable, Equatable {
    /// User name or password rejected.
    case authenticationFailed
    /// The server can't be reached.
    case unreachable
    /// The server has no share by that name (or none this user may see).
    case noSuchShare
    /// Any other NetFS status.
    case failed(Int32)
}

/// Mounts and unmounts SMB shares. The real one is ``NetFSMounter``; tests use a fake.
public protocol SMBMounter: Sendable {
    /// Mounts `url` (`smb://host[:port]/share`, no user info) and returns where. A share that is
    /// already mounted is returned as is, with `ownedByUs` off.
    func mount(_ url: URL, user: String?, password: String?) async throws -> SMBMount
    /// Unmounts a share this app mounted.
    func unmount(_ mount: SMBMount) async
    /// Whether the share is still mounted (Finder's Eject or a dropped server unmounts it).
    func isMounted(_ mount: SMBMount) -> Bool
}

/// Mounts with the system's SMB client through NetFS (ADR 0012), without its login window:
/// the password comes from DualPane's own prompt and Keychain item.
public struct NetFSMounter: SMBMounter {
    private static let logger = os.Logger(subsystem: "app.dualpane", category: "smb")

    /// Creates a mounter.
    public init() {}

    public func mount(_ url: URL, user: String?, password: String?) async throws -> SMBMount {
        if let existing = Self.mountedVolume(for: url) {
            return SMBMount(point: existing, ownedByUs: false)
        }
        let openOptions = NSMutableDictionary()
        openOptions["UIOption"] = "NoUI" // kNAUIOptionKey / kNAUIOptionNoUI: never show the system's dialog
        if user == nil {
            openOptions["Guest"] = true // kNetFSUseGuestKey
        }
        let state = MountState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.set(continuation)
                var requestID: AsyncRequestID?
                // The block runs on a global queue when the mount finishes (or fails).
                let status = NetFSMountURLAsync(
                    url as CFURL, nil, user as CFString?, password as CFString?, openOptions, nil, &requestID,
                    // NetFS (a C API) reports on a dispatch queue.
                    DispatchQueue.global(qos: .userInitiated) // swiftlint:disable:this no_dispatch_queue
                ) { status, _, mountpoints in
                    if status == 0, let first = (mountpoints as? [String])?.first {
                        state.resume(.success(SMBMount(point: URL(fileURLWithPath: first), ownedByUs: true)))
                    } else {
                        state.resume(.failure(Self.error(status)))
                    }
                }
                state.setRequest(requestID)
                if status != 0 {
                    // Failed before starting: the block won't run.
                    state.resume(.failure(Self.error(status)))
                }
            }
        } onCancel: {
            // NetFS doesn't call the block for a cancelled request, so resume here.
            state.cancel()
        }
    }

    public func unmount(_ mount: SMBMount) async {
        guard mount.ownedByUs else { return }
        do {
            try await FileManager.default.unmountVolume(at: mount.point)
        } catch {
            // Usually "in use" (a Terminal or Finder window there); the system unmounts it later.
            Self.logger.notice("Unmounting a share failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func isMounted(_ mount: SMBMount) -> Bool {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
        return volumes.contains { $0.standardizedFileURL.path == mount.point.standardizedFileURL.path }
    }

    /// The mount point of `url` if the share is already mounted, matched by host and share name.
    static func mountedVolume(for url: URL) -> URL? {
        let keys: [URLResourceKey] = [.volumeURLForRemountingKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: []) ?? []
        return volumes.first { volume in
            guard let remount = try? volume.resourceValues(forKeys: Set(keys)).volumeURLForRemounting else {
                return false
            }
            return sameShare(remount, url)
        }
    }

    /// Host and share compared without case (SMB names aren't case-sensitive); user and port ignored.
    static func sameShare(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.scheme?.lowercased() == "smb" && rhs.scheme?.lowercased() == "smb"
            && lhs.host()?.lowercased() == rhs.host()?.lowercased()
            && lhs.path(percentEncoded: false).lowercased().trimmingCharacters(in: ["/"])
            == rhs.path(percentEncoded: false).lowercased().trimmingCharacters(in: ["/"])
    }

    static func error(_ status: Int32) -> SMBMountError {
        switch status {
        case EAUTH, EACCES, EPERM, -5045, -5046, -5999: .authenticationFailed
        case ETIMEDOUT, EHOSTUNREACH, EHOSTDOWN, ECONNREFUSED, ENETUNREACH: .unreachable
        case ENOENT, -5998: .noSuchShare
        default: .failed(status)
        }
    }
}

/// The continuation and request id of one mount, resumed exactly once from whichever comes
/// first: NetFS's block, a synchronous failure, or cancellation.
private final class MountState: Sendable {
    private struct Inner {
        var continuation: CheckedContinuation<SMBMount, any Error>?
        var request: AsyncRequestID?
        var cancelled = false
    }

    private let inner = OSAllocatedUnfairLock(uncheckedState: Inner())

    func set(_ continuation: CheckedContinuation<SMBMount, any Error>) {
        let cancelled = inner.withLockUnchecked { inner in
            inner.continuation = continuation
            return inner.cancelled
        }
        if cancelled {
            resume(.failure(CancellationError()))
        }
    }

    func setRequest(_ request: AsyncRequestID?) {
        inner.withLockUnchecked { $0.request = request }
    }

    func resume(_ result: Result<SMBMount, any Error>) {
        let continuation = inner.withLockUnchecked { inner in
            defer { inner.continuation = nil }
            return inner.continuation
        }
        continuation?.resume(with: result)
    }

    func cancel() {
        let request = inner.withLockUnchecked { inner in
            inner.cancelled = true
            return inner.request
        }
        if let request {
            NetFSMountURLCancel(request)
        }
        resume(.failure(CancellationError()))
    }
}
