import SwiftUI

/// The app's Settings window (⌘,). Values are stored in `UserDefaults`; never secrets.
public struct DualPaneSettingsView: View {
    /// `@AppStorage` reads and writes one `UserDefaults` key and re-renders the view when it changes.
    @AppStorage(TerminalApp.preferenceKey) private var terminalApp = TerminalApp.defaultApp.rawValue
    private let installed: Set<TerminalApp>

    /// Creates the view. `terminal` tells which terminal apps are installed.
    public init(terminal: TerminalLauncher = .live()) {
        installed = Set(terminal.installedApps)
    }

    public var body: some View {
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
