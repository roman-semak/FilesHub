import AppKit
import Core
import UI

/// Fills the sidebar with places on the local disk: standard folders and mounted volumes.
/// It lives in the app because only the app knows the local provider is in use.
@MainActor
final class LocalPlaces {
    let sidebar: SidebarModel
    private var observers: [any NSObjectProtocol] = []

    init() {
        sidebar = SidebarModel(favorites: Self.favorites(), volumes: Self.volumes())
        // Folders pinned in an earlier session; saving starts after they are restored.
        sidebar.pin(PinnedFolders.load(), notify: false)
        sidebar.onPinnedChange = { PinnedFolders.save($0) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification,
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // `queue: .main` runs this on the main thread; the compiler can't see that through the closure.
                MainActor.assumeIsolated { self?.sidebar.volumes = Self.volumes() }
            })
        }
    }

    isolated deinit {
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    /// Finder's standard places, with Finder's Go-menu shortcuts. Missing folders are skipped.
    private static func favorites() -> [SidebarItem] {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        func folder(_ directory: FileManager.SearchPathDirectory) -> URL? {
            fileManager.urls(for: directory, in: .userDomainMask).first
        }
        func place(_ url: URL?, _ title: String, _ image: String, _ shortcut: SidebarItem.Shortcut) -> SidebarItem? {
            guard let url, fileManager.fileExists(atPath: url.path),
                  let path = try? VFSPath(url.path) else { return nil }
            return SidebarItem(path: path, title: title, systemImage: image, shortcut: shortcut)
        }
        return [
            place(home, String(localized: "Home"), "house", .init("h", modifiers: [.command, .shift])),
            place(
                folder(.desktopDirectory),
                String(localized: "Desktop"),
                "menubar.dock.rectangle",
                .init("d", modifiers: [.command, .shift])
            ),
            place(
                folder(.documentDirectory),
                String(localized: "Documents"),
                "doc",
                .init("o", modifiers: [.command, .shift])
            ),
            place(
                folder(.downloadsDirectory),
                String(localized: "Downloads"),
                "arrow.down.circle",
                .init("l", modifiers: [.command, .option])
            ),
            place(
                URL(fileURLWithPath: "/Applications"),
                String(localized: "Applications"),
                "square.grid.3x3",
                .init("a", modifiers: [.command, .shift])
            ),
        ].compactMap(\.self)
    }

    /// Browsable mounted volumes, the startup disk first.
    private static func volumes() -> [SidebarItem] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsInternalKey, .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.volumeIsBrowsable != false,
                  let path = try? VFSPath(url.path)
            else { return nil }
            let title = values.volumeLocalizedName ?? url.lastPathComponent
            let image = values.volumeIsInternal == true ? "internaldrive" : "externaldrive"
            return SidebarItem(path: path, title: title, systemImage: image)
        }
    }
}
