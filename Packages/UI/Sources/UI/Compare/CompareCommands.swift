import SwiftUI

/// The Commands menu entry for Compare Folders. A separate `Commands` value, so other power tools
/// can add their own without touching ``DualPaneCommands``.
public struct CompareCommands: Commands {
    @FocusedValue(\.dualPane) private var model: DualPaneViewModel?

    /// Creates the commands.
    public init() {}

    public var body: some Commands {
        CommandMenu(String(localized: "Commands", bundle: .module)) {
            // ⌃⌘C: Total Commander's Shift+F2 needs the Fn key on most Mac keyboards.
            Button(String(localized: "Compare Folders…", bundle: .module)) { model?.compareFolders() }
                .keyboardShortcut("c", modifiers: [.command, .control])
                .disabled(!(model?.canCompareFolders ?? false))
        }
    }
}
