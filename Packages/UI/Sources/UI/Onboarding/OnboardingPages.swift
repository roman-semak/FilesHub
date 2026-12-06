import AppKit
import SwiftUI

/// A page's title and a line under it.
struct OnboardingHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.title.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .foregroundStyle(.secondary)
                // Wrap instead of truncating (long Ukrainian lines, larger text sizes).
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Page 1: what DualPane is.
struct OnboardingWelcomePage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                OnboardingHeader(
                    title: String(localized: "Welcome to DualPane", bundle: .module),
                    subtitle: String(
                        localized: "A keyboard-first file manager with two panes side by side.",
                        bundle: .module
                    )
                )
            }
            VStack(alignment: .leading, spacing: 12) {
                feature("rectangle.split.2x1", String(
                    localized: "Copy and move between two folders without dragging.",
                    bundle: .module
                ))
                feature("network", String(
                    localized: "Browse SFTP, FTP, SMB, WebDAV, S3, Google Drive and Dropbox like local folders.",
                    bundle: .module
                ))
                feature("archivebox", String(
                    localized: "Open archives as folders, compare and sync folders, rename in batches.",
                    bundle: .module
                ))
                feature("command", String(
                    localized: "Reach every action from the keyboard and the command palette.",
                    bundle: .module
                ))
            }
        }
    }

    private func feature(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
        }
    }
}

/// Last page: the keys worth knowing on day one.
struct OnboardingTourPage: View {
    private struct Key: Identifiable {
        let keys: String
        let action: String
        var id: String {
            keys
        }
    }

    private var keys: [Key] {
        [
            Key(keys: "Tab", action: String(localized: "Switch to the other pane", bundle: .module)),
            Key(keys: "F3", action: String(localized: "View the file", bundle: .module)),
            Key(keys: "F4", action: String(localized: "Edit the file", bundle: .module)),
            Key(keys: "F5", action: String(localized: "Copy to the other pane", bundle: .module)),
            Key(keys: "F6", action: String(localized: "Move to the other pane", bundle: .module)),
            Key(keys: "F7", action: String(localized: "New folder", bundle: .module)),
            Key(keys: "F8", action: String(localized: "Move to the Trash", bundle: .module)),
            Key(keys: "⌘K", action: String(localized: "Command palette: every action by name", bundle: .module)),
            Key(keys: String(localized: "Space", bundle: .module), action: String(
                localized: "Quick Look",
                bundle: .module
            )),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OnboardingHeader(
                title: String(localized: "Core Keys", bundle: .module),
                subtitle: String(
                    localized: "You can change any shortcut later in Settings. On a laptop, F-keys may need Fn.",
                    bundle: .module
                )
            )
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                ForEach(keys) { key in
                    GridRow {
                        Text(key.keys)
                            .font(.system(.body, design: .monospaced).weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                            .gridColumnAlignment(.trailing)
                        Text(key.action)
                    }
                    // Read as "F5, Copy to the other pane".
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
