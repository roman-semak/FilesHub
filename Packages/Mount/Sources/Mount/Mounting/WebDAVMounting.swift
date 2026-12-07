import Foundation

/// Mounts and unmounts a WebDAV URL with the system's client. The real one is
/// ``NetFSWebDAVMounter``; tests use a fake, so no test ever performs a system mount.
public protocol WebDAVMounting: Sendable {
    /// Mounts `url` (no user info in it) with the given credentials and returns the mount point.
    /// Throws ``MountError/mountFailed(name:status:)``.
    func mount(_ url: URL, name: String, user: String, password: String) async throws -> URL
    /// Unmounts. With `force`, open files don't keep the volume mounted (used when the app quits,
    /// because the server goes away with it). Throws ``MountError/busy(name:)``.
    func unmount(_ mountPoint: URL, name: String, force: Bool) async throws
    /// Whether `mountPoint` is still mounted (Finder's Eject unmounts without telling us).
    func isMounted(_ mountPoint: URL) -> Bool
}
