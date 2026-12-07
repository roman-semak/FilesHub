import Darwin
import Foundation
import NetFS
import os

/// Mounts through NetFS, the API behind Finder's "Connect to Server" (it runs `mount_webdav` for
/// `http` URLs). The user name and password are handed to `NetFSMountURLAsync` as values in
/// memory: they never appear in a process's arguments, a URL, a file or the Keychain
/// (`kNAUIOptionNoUI` also keeps the system from offering to save them). ADR 0017.
public struct NetFSWebDAVMounter: WebDAVMounting {
    private static let logger = os.Logger(subsystem: "app.dualpane", category: "mount")

    /// Creates a mounter.
    public init() {}

    public func mount(_ url: URL, name: String, user: String, password: String) async throws -> URL {
        let openOptions = NSMutableDictionary()
        openOptions["UIOption"] = "NoUI" // kNAUIOptionKey / kNAUIOptionNoUI: never show the system's dialogs
        let state = ResumeOnce<URL>()
        let request = RequestBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.set(continuation)
                var requestID: AsyncRequestID?
                let status = NetFSMountURLAsync(
                    url as CFURL, nil, user as CFString, password as CFString, openOptions, nil, &requestID,
                    // NetFS (a C API) reports on a dispatch queue.
                    DispatchQueue.global(qos: .userInitiated) // swiftlint:disable:this no_dispatch_queue
                ) { status, _, mountpoints in
                    if status == 0, let first = (mountpoints as? [String])?.first {
                        state.resume(.success(URL(fileURLWithPath: first, isDirectory: true)))
                    } else {
                        state.resume(.failure(MountError.mountFailed(name: name, status: status)))
                    }
                }
                request.set(requestID)
                if status != 0 {
                    // Failed before starting: the block won't run.
                    state.resume(.failure(MountError.mountFailed(name: name, status: status)))
                }
            }
        } onCancel: {
            // NetFS doesn't call the block for a cancelled request, so resume here.
            request.cancel()
            state.resume(.failure(CancellationError()))
        }
    }

    public func unmount(_ mountPoint: URL, name: String, force: Bool) async throws {
        do {
            try await FileManager.default.unmountVolume(at: mountPoint, options: [.withoutUI])
            return
        } catch {
            Self.logger.notice("Unmounting a volume failed: \(error.localizedDescription, privacy: .public)")
            guard force else { throw MountError.busy(name: name) }
        }
        // unmount(2) with MNT_FORCE: allowed for the user who mounted it, no admin rights needed.
        if Darwin.unmount(mountPoint.path, MNT_FORCE) != 0, isMounted(mountPoint) {
            throw MountError.busy(name: name)
        }
    }

    public func isMounted(_ mountPoint: URL) -> Bool {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
        return volumes.contains { $0.standardizedFileURL.path == mountPoint.standardizedFileURL.path }
    }
}

/// The NetFS request id, so a cancelled task can cancel the mount.
private final class RequestBox: Sendable {
    private let id = OSAllocatedUnfairLock<AsyncRequestID?>(uncheckedState: nil)

    func set(_ request: AsyncRequestID?) {
        id.withLockUnchecked { $0 = request }
    }

    func cancel() {
        if let request = id.withLockUnchecked({ $0 }) {
            NetFSMountURLCancel(request)
        }
    }
}
