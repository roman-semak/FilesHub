import Core
import Foundation
import os
import VFS

/// Mounts provider folders in Finder: one local WebDAV server per mount, mounted by the system
/// (ADR 0017). One instance per app.
///
/// The order matters both ways: the server starts before the mount and stops only after the
/// unmount. A mount whose server is gone makes Finder hang on it until it gives up.
public actor MountService {
    private struct Entry {
        let volume: MountedVolume
        let server: WebDAVServer
    }

    private let mounter: any WebDAVMounting
    private var entries: [MountedVolume.ID: Entry] = [:]
    private static let logger = os.Logger(subsystem: "app.dualpane", category: "mount")

    /// Creates a service. The app passes ``NetFSWebDAVMounter``; tests pass a fake.
    public init(mounter: any WebDAVMounting) {
        self.mounter = mounter
    }

    /// The active mounts, oldest first.
    public var volumes: [MountedVolume] {
        entries.values.map(\.volume).sorted { $0.mountPoint.path < $1.mountPoint.path }
    }

    /// Mounts `root` of `provider` as a volume called `name` (cleaned up for use as a URL component
    /// and volume name). Throws ``MountError``.
    public func mount(_ provider: any FileSystemProvider, root: VFSPath, name: String) async throws -> MountedVolume {
        let volumeName = Self.volumeName(from: name)
        if entries.values.contains(where: { $0.volume.providerID == provider.id && $0.volume.root == root }) {
            throw MountError.alreadyMounted(name: volumeName)
        }
        let credentials = MountCredentials.random()
        let server = WebDAVServer(provider: provider, root: root, volumeName: volumeName, credentials: credentials)
        let url: URL
        do {
            url = try await server.start()
        } catch {
            Self.logger.error("The mount server didn't start: \(error.localizedDescription, privacy: .public)")
            throw MountError.serverFailed
        }
        let point: URL
        do {
            point = try await mounter.mount(
                url,
                name: volumeName,
                user: credentials.user,
                password: credentials.password
            )
        } catch {
            await server.stop()
            throw error
        }
        let volume = MountedVolume(name: volumeName, providerID: provider.id, root: root, mountPoint: point)
        entries[volume.id] = Entry(volume: volume, server: server)
        Self.logger.info("Mounted a volume (provider \(provider.id.rawValue, privacy: .public))")
        return volume
    }

    /// Unmounts and stops the server. A busy volume stays mounted (and served) unless `force`.
    public func unmount(_ id: MountedVolume.ID, force: Bool = false) async throws {
        guard let entry = entries[id] else { return }
        if mounter.isMounted(entry.volume.mountPoint) {
            try await mounter.unmount(entry.volume.mountPoint, name: entry.volume.name, force: force)
        }
        entries[id] = nil
        await entry.server.stop()
    }

    /// Unmounts every volume of `provider` (before disconnecting from its server). Busy volumes
    /// are forced: their provider is about to go away.
    public func unmountAll(of provider: ProviderID) async {
        for entry in entries.values where entry.volume.providerID == provider {
            try? await unmount(entry.volume.id, force: true)
        }
    }

    /// Unmounts everything, forcing busy volumes (the app is quitting and the servers go with it).
    public func unmountAll() async {
        for id in entries.keys {
            do {
                try await unmount(id, force: true)
            } catch {
                Self.logger.error("A volume stayed mounted at quit")
                if let entry = entries.removeValue(forKey: id) {
                    await entry.server.stop()
                }
            }
        }
    }

    /// Forgets mounts that are gone (ejected in Finder, or dropped by the system after the server
    /// stopped answering) and stops their servers. Returns the remaining mounts.
    @discardableResult
    public func pruneUnmounted() async -> [MountedVolume] {
        for (id, entry) in entries where !mounter.isMounted(entry.volume.mountPoint) {
            entries[id] = nil
            await entry.server.stop()
        }
        return volumes
    }

    /// A name usable as a URL component and volume name: no `/` or `:`, no leading dot, at most
    /// 64 characters, never empty.
    static func volumeName(from name: String) -> String {
        let replaced = name.map { "/:\0".contains($0) || $0.isNewline ? "-" : String($0) }.joined()
        var cleaned = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        cleaned = String(cleaned.prefix(64)).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "DualPane" : cleaned
    }
}
