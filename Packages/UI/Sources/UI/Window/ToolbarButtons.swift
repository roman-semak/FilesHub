import SwiftUI

/// The quick buttons in the window toolbar: navigation, and the file commands people use most. They act on the active
/// pane
/// and are enabled by the same check as the menus and the palette, so a pane that can't do a command greys it.
enum ToolbarCommands {
    /// A toolbar item: the command and the symbol drawn for it (the palette's symbols don't all read well small).
    struct Item: Equatable {
        let command: PaneCommand
        let symbol: String
    }

    static let files: [Item] = [
        Item(command: .newFolder, symbol: "folder.badge.plus"),
        Item(command: .newFile, symbol: "doc.badge.plus"),
        Item(command: .copyToOtherPane, symbol: "doc.on.doc"),
        Item(command: .moveToOtherPane, symbol: "arrow.right.square"),
    ]

    /// History and parent folder: Back also leaves an archive, Up does at an archive's root.
    static let navigation: [Item] = [
        Item(command: .back, symbol: "chevron.backward"),
        Item(command: .forward, symbol: "chevron.forward"),
        Item(command: .goUp, symbol: "arrow.up"),
    ]

    /// The tooltip: the command's name as the menu says it, and its key in the active keymap.
    @MainActor
    static func help(for command: PaneCommand, model: DualPaneViewModel) -> String {
        let title = MenuItems.title(of: .pane(command), model: model)
        guard let keys = model.keymap.displayShortcut(for: .pane(command))?.displayString else { return title }
        return "\(title) (\(keys))"
    }
}

/// Icon-only buttons with the name and key in the tooltip.
struct ToolbarButtons: View {
    let items: [ToolbarCommands.Item]
    let model: DualPaneViewModel

    var body: some View {
        ForEach(items, id: \.command) { button in
            Button {
                model.perform(button.command, from: model.activeSide)
            } label: {
                Label(MenuItems.title(of: .pane(button.command), model: model), systemImage: button.symbol)
                    .labelStyle(.iconOnly)
            }
            .disabled(!model.isAvailable(button.command))
            .help(ToolbarCommands.help(for: button.command, model: model))
        }
    }
}
