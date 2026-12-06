import SwiftUI

/// Menu items for the ⌘K command palette (View menu) and Quick Open (⌘P, in place of Print, which
/// a file manager doesn't have). A separate `Commands` value, like ``CompareCommands``.
public struct PaletteCommands: Commands {
    @FocusedValue(\.dualPane) private var model: DualPaneViewModel?

    /// Creates the commands.
    public init() {}

    public var body: some Commands {
        CommandGroup(replacing: .printItem) {
            Button(WindowCommand.quickOpen.info.title) { model?.showQuickOpen() }
                .keyboardShortcut("p")
                .disabled(!(model?.canShowPalette ?? false))
        }
        CommandGroup(before: .sidebar) {
            // ⇧⌘P (VS Code, Xcode) works too: see `View.commandPalette(_:)`.
            Button(String(localized: "Command Palette…", bundle: .module)) { model?.showCommandPalette() }
                .keyboardShortcut("k")
                .disabled(!(model?.canShowPalette ?? false))
            Divider()
        }
    }
}

extension View {
    /// Presents the window's palette or Quick Open as a sheet, and adds the ⇧⌘P alternative for
    /// the palette (a menu item can hold only one shortcut).
    func commandPalette(_ window: DualPaneViewModel) -> some View {
        sheet(
            item: Binding(get: { window.palette }, set: {
                // Only a dismissal by the user; `closePalette(then:)` has already cleared it.
                if $0 == nil, window.palette != nil {
                    window.closePalette()
                }
            }),
            onDismiss: { window.paletteDidDismiss() },
            content: { overlay in
                switch overlay {
                case let .commands(model):
                    CommandPaletteView(
                        model: model,
                        onRun: { window.runSelectedCommand(model) },
                        onClose: { window.closePalette() }
                    )
                case let .quickOpen(model):
                    QuickOpenView(
                        model: model,
                        onChoose: { window.openQuickOpenResult($0, $1) },
                        onClose: { window.closePalette() }
                    )
                }
            }
        )
        .background {
            // An invisible button is the SwiftUI way to bind a second key shortcut in a window.
            Button(String(localized: "Command Palette…", bundle: .module)) { window.showCommandPalette() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .disabled(!window.canShowPalette)
        }
    }
}
