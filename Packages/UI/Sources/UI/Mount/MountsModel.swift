import AppKit
import Core
import Mount
import Observation
import VFS

/// The folders mounted in Finder, shared by every window (sidebar, commands, quit check).
/// A main-actor mirror of the ``MountService`` actor, which does the work off the main thread.
@MainActor
@Observable
public final class MountsModel {
    /// The active mounts.
    public private(set) var volumes: [MountedVolume] = []
    /// `provider id + path` of mounts being set up, to disable the command meanwhile.
    public private(set) var pending: Set<String> = []
    @ObservationIgnored private let service: MountService
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    /// Creates the model. `watchesVolumes` follows Finder's Eject (off in tests).
    public init(service: MountService, watchesVolumes: Bool = true) {
        self.service = service
        guard watchesVolumes else { return }
        let center = NSWorkspace.shared.notificationCenter
        let name = NSWorkspace.didUnmountNotification
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            // `queue: .main` runs this on the main thread; the compiler can't see that through the closure.
            MainActor.assumeIsolated { self?.refresh() }
        })
    }

    isolated deinit {
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    /// The mount that shows `path` of `provider`, if any (the innermost when they nest).
    public func volume(containing path: VFSPath, of provider: ProviderID) -> MountedVolume? {
        volumes.filter { $0.contains(path, of: provider) }.max { $0.root.components.count < $1.root.components.count }
    }

    /// Whether `path` of `provider` is being mounted right now.
    public func isPending(_ path: VFSPath, of provider: ProviderID) -> Bool {
        pending.contains(Self.key(path, provider))
    }

    /// Mounts `root` of `provider` as `name`.
    @discardableResult
    public func mount(_ provider: any FileSystemProvider, root: VFSPath, name: String) async throws -> MountedVolume {
        let key = Self.key(root, provider.id)
        pending.insert(key)
        defer { pending.remove(key) }
        let volume = try await service.mount(provider, root: root, name: name)
        volumes = await service.volumes
        return volume
    }

    /// Unmounts one volume. A busy volume throws ``MountError/busy(name:)`` and stays.
    public func unmount(_ volume: MountedVolume) async throws {
        defer { refresh() }
        try await service.unmount(volume.id)
    }

    /// Unmounts the volumes of `provider` before its connection closes.
    public func unmountAll(of provider: ProviderID) async {
        await service.unmountAll(of: provider)
        volumes = await service.volumes
    }

    /// Unmounts everything (on quit).
    public func unmountAll() async {
        await service.unmountAll()
        volumes = []
    }

    /// Drops mounts that disappeared (Finder's Eject, a dropped connection).
    public func refresh() {
        Task {
            volumes = await service.pruneUnmounted()
        }
    }

    private static func key(_ path: VFSPath, _ provider: ProviderID) -> String {
        provider.rawValue + "\u{0}" + path.string
    }
}
