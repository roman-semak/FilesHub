import AppKit
import Core
import Mount
import VFS

public extension DualPaneViewModel {
    /// Whether "Mount in Finder" can run: the active pane shows a server or archive (a local
    /// folder is already in Finder) that isn't mounted yet.
    var canMountActivePane: Bool {
        // A search results list is not a folder: there is nothing to mount.
        guard let mounts, !activePane.isResultsList else { return false }
        let pane = activePane
        if let local = fileURLProvider, pane.provider.id == local.id {
            return false
        }
        return mounts.volume(containing: pane.path, of: pane.provider.id) == nil
            && !mounts.isPending(pane.path, of: pane.provider.id)
    }

    /// The Finder mount that shows the active pane's folder, if any.
    var activeMount: MountedVolume? {
        mounts?.volume(containing: activePane.path, of: activePane.provider.id)
    }

    /// Mounts the active pane's folder in Finder and opens it there.
    func mountActivePane() {
        guard canMountActivePane, let mounts else { return }
        let pane = activePane
        let name = pane.path.isRoot ? (activeServer?.name ?? pane.locationName ?? "DualPane") : pane.path.name
        Task {
            do {
                let volume = try await mounts.mount(pane.provider, root: pane.path, name: name)
                mountOpener(volume.mountPoint)
            } catch {
                mountFailure = Self.mountFailure(name: name, error: error)
            }
        }
    }

    /// Unmounts the Finder disk that shows the active pane's folder.
    func unmountActivePane() {
        if let volume = activeMount {
            unmount(volume)
        }
    }

    /// Unmounts `volume`; a failure (usually "in use") is shown as an alert.
    func unmount(_ volume: MountedVolume) {
        guard let mounts else { return }
        Task {
            do {
                try await mounts.unmount(volume)
            } catch {
                mountFailure = Self.mountFailure(name: volume.name, error: error)
            }
        }
    }

    /// Opens a mounted volume in Finder.
    func revealInFinder(_ volume: MountedVolume) {
        mountOpener(volume.mountPoint)
    }

    private static func mountFailure(name: String, error: any Error) -> ConnectionFailure {
        let localized = error as? LocalizedError
        return ConnectionFailure(
            serverName: name,
            message: localized?.errorDescription ?? error.localizedDescription,
            detail: localized?.failureReason
        )
    }
}
