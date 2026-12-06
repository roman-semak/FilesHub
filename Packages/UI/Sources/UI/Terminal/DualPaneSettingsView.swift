import Plugins
import SwiftUI

/// The app's Settings window (⌘,): General, Appearance, Keyboard and Plugins tabs. Values are
/// stored in `UserDefaults`, theme files and `keymap.json`; never secrets.
public struct DualPaneSettingsView: View {
    /// `@AppStorage` reads and writes one `UserDefaults` key and re-renders the view when it changes.
    @AppStorage(TerminalApp.preferenceKey) private var terminalApp = TerminalApp.defaultApp.rawValue
    /// The app's themes, from the environment (`.environment(themeController)` in the app).
    @Environment(ThemeController.self) private var themes: ThemeController?
    /// The app's keymap, injected with `.environment(_:)`; the Keyboard tab needs it.
    @Environment(KeymapStore.self) private var keymap: KeymapStore?
    /// The app's plugins, injected with `.environment(_:)`; the Plugins tab needs it.
    @Environment(PluginManager.self) private var plugins: PluginManager?
    private let installed: Set<TerminalApp>

    /// Creates the view. `terminal` tells which terminal apps are installed.
    public init(terminal: TerminalLauncher = .live()) {
        installed = Set(terminal.installedApps)
    }

    public var body: some View {
        // A `TabView` inside `Settings` gets the standard toolbar-style preference tabs (⌘← / ⌘→ too).
        TabView {
            general
                .tabItem { Label(String(localized: "General", bundle: .module), systemImage: "gearshape") }
            if let themes {
                AppearanceSettingsView(controller: themes)
                    .frame(width: 520, height: 560)
                    .tabItem {
                        Label(String(localized: "Appearance", bundle: .module), systemImage: "paintpalette")
                    }
            }
            if let keymap {
                KeyboardSettingsView(store: keymap)
                    .tabItem { Label(String(localized: "Keyboard", bundle: .module), systemImage: "keyboard") }
            }
            if let plugins {
                PluginsSettingsView(manager: plugins)
                    .tabItem {
                        Label(String(localized: "Plugins", bundle: .module), systemImage: "puzzlepiece.extension")
                    }
            }
        }
    }

    private var general: some View {
        Form {
            Picker(String(localized: "Open in Terminal uses", bundle: .module), selection: $terminalApp) {
                ForEach(TerminalApp.allCases) { app in
                    Text(title(for: app))
                        .tag(app.rawValue)
                        .disabled(!installed.contains(app))
                }
            }
            Text(String(localized: "Opens the active pane’s folder (⌃⌥T).", bundle: .module))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func title(for app: TerminalApp) -> String {
        installed.contains(app)
            ? app.displayName
            : String(localized: "\(app.displayName) (not installed)", bundle: .module)
    }
}
