import AppKit
import Features
import Mount
import os
import Plugins
import Providers
import SwiftUI
import UI

/// App entry point. It is kept thin: it builds the dependencies and hands them to the views.
@main
struct DualPaneApp: App {
    /// Constructor injection target for the update mechanism: a manual check against GitHub Releases (ADR 0002).
    private let updater: any UpdaterService = GitHubReleasesUpdater.live()
    /// The only place a concrete provider is chosen. The UI package sees just `FileSystemProvider`.
    private let localProvider: LocalProvider
    /// Standard folders and volumes for the sidebar.
    @State private var places = LocalPlaces()
    /// Saved servers and connection prompts, shared by all windows.
    @State private var remote: RemoteServices?
    /// Git status for local panes, shared by all windows (it finds `git` once).
    private let gitStatus = GitStatusService()
    /// The welcome window's state, shared by its scene, the Help menu and the main window.
    @State private var onboarding = OnboardingModel.live()
    /// Pane themes, shared by all windows and Settings (user themes live in Application Support).
    @State private var themes = ThemeController(store: ThemeStore())
    /// The active keymap (preset + keymap.json), shared by every window, the menus and Settings.
    @State private var keymap: KeymapStore
    /// JavaScript plugins (all disabled until the user enables them in Settings ▸ Plugins, ADR 0016).
    @State private var plugins: PluginManager
    /// Folders mounted in Finder through the local WebDAV server, shared by all windows (ADR 0017).
    @State private var mounts = MountsModel(service: MountService(mounter: NetFSWebDAVMounter()))
    /// `@NSApplicationDelegateAdaptor` lets a SwiftUI app keep an AppKit delegate (here: the quit check).
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        let localProvider = LocalProvider()
        self.localProvider = localProvider
        _remote = State(initialValue: RemoteServices(local: localProvider))
        let keymap = KeymapStore.live()
        let plugins = PluginManager.live()
        // Enabled plugins' commands become bindable keymap commands.
        keymap.follow(plugins)
        _keymap = State(initialValue: keymap)
        _plugins = State(initialValue: plugins)
        Task { await plugins.reload() }
        Logger.app.info("DualPane launched")
        // Panes have their own tabs (⌘T); macOS window tabs would compete for the same shortcuts.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup {
            MainWindowView(
                provider: localProvider, sidebar: places.sidebar, remote: remote, gitStatus: gitStatus,
                plugins: plugins,
                mounts: mounts,
                operations: appDelegate.operations
            )
            .onAppear {
                appDelegate.remoteEdits = remote?.edits
                appDelegate.mounts = mounts
            }
            .presentsOnboardingAtLaunch(onboarding)
            // Panes and path bars read the theme from the environment and follow its changes.
            .environment(themes)
            .environment(keymap)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button(String(localized: "Check for Updates…")) {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
            DualPaneCommands(keymap: keymap)
            PaletteCommands()
            OnboardingCommands()
        }
        Settings {
            DualPaneSettingsView()
                .environment(themes)
                .environment(keymap)
                .environment(plugins)
        }
        OnboardingScene(model: onboarding)
    }
}
