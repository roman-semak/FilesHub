import AppKit
import Connections
import Core
import Features
import Plugins
import Providers
import SwiftUI
import UI
import VFS

/// One window: two panes on the given provider, starting in the user's home folder.
struct MainWindowView: View {
    /// `@State` keeps the model alive across SwiftUI re-renders. Its initial value is only used the
    /// first time, so each window gets its own pair of panes.
    @State private var panes: DualPaneViewModel
    private let operations: OperationsRegistry?

    init(
        provider: any FileSystemProvider,
        sidebar: SidebarModel,
        remote: RemoteServices?,
        gitStatus: (any GitStatusProviding)? = nil,
        plugins: PluginManager? = nil,
        mounts: MountsModel? = nil,
        operations: OperationsRegistry? = nil
    ) {
        self.operations = operations
        // Archive passwords are asked through the same sheets as server passwords, so a window
        // without servers still gets its own prompt center.
        let prompts = remote?.prompts ?? AuthPromptCenter()
        let panes = Self.makePanes(provider: provider, sidebar: sidebar, gitStatus: gitStatus, prompts: prompts)
        panes.servers = remote?.servers
        panes.authPrompts = prompts
        panes.remoteEdits = remote?.edits
        panes.plugins = plugins
        panes.mounts = mounts
        _panes = State(initialValue: panes)
    }

    var body: some View {
        DualPaneView(model: panes)
            .frame(minWidth: 900, minHeight: 500)
            // Here, not in `init`: SwiftUI builds throwaway models there, only this one is on screen.
            .onAppear { operations?.register(panes.operations) }
    }

    private static func makePanes(
        provider: any FileSystemProvider,
        sidebar: SidebarModel,
        gitStatus: (any GitStatusProviding)?,
        prompts: AuthPromptCenter
    ) -> DualPaneViewModel {
        let home = (try? VFSPath(FileManager.default.homeDirectoryForCurrentUser.path)) ?? .root
        let left = PaneViewModel(provider: provider, path: home)
        let right = PaneViewModel(provider: provider, path: home)
        // The app knows this provider is the local disk, so "open" hands the file to the default app.
        let openLocally: @MainActor (FileItem) -> Void = { item in
            NSWorkspace.shared.open(URL(fileURLWithPath: item.path.string))
        }
        let localURL: @MainActor (FileItem) -> URL? = { URL(fileURLWithPath: $0.path.string) }
        // The view mode and size of the last session; later changes are remembered for the next one.
        let viewSettings = PaneViewSettings.load()
        for pane in [left, right] {
            pane.viewSettings = viewSettings
            pane.onViewSettingsChange = { $0.save() }
            pane.onOpenFile = openLocally
            pane.previewURL = localURL
            // Git runs on local paths only, so only local panes get a Git source.
            pane.gitStatusSource = gitStatus
        }
        let model = DualPaneViewModel(left: left, right: right, sidebar: sidebar)
        // Files pasted or dropped from Finder are local files.
        model.fileURLProvider = provider
        // Archives on this disk are read in place; others are downloaded to a temp file first (ADR 0015).
        // Passwords of encrypted zips are asked for, and kept in the Keychain only if the user says so.
        model.archives = LibArchiveService(
            localProviderID: provider.id,
            passwordPrompter: prompts,
            passwordStore: KeychainSecretStore(service: "app.dualpane.archives", label: "DualPane archive password")
        )
        // Search uses Spotlight on this provider; the app is the place that knows it is the local disk,
        // where a path is a POSIX path.
        model.searchService = SearchService(index: SpotlightSearchEngine(
            providerID: provider.id,
            fileURL: { URL(fileURLWithPath: $0.string) },
            path: { try? VFSPath($0.path) }
        ))
        return model
    }
}
