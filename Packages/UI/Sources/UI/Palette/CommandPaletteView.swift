import SwiftUI

/// The ⌘K command palette: a search field over the ranked commands.
struct CommandPaletteView: View {
    @Bindable var model: CommandPaletteModel
    let onRun: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "command")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                PaletteSearchField(
                    text: $model.query,
                    placeholder: String(localized: "Type a command", bundle: .module),
                    onMove: move,
                    onSubmit: { _ in onRun() },
                    onCancel: onClose
                )
            }
            .padding(12)
            Divider()
            if model.rows.isEmpty {
                Text(String(localized: "No matching commands", bundle: .module))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PaletteList(rows: model.rows, selection: model.selection, onClick: click) { row, isSelected in
                    PaletteRow(
                        symbol: row.command.symbol,
                        title: row.command.title,
                        titleHighlights: row.highlights,
                        subtitle: row.command.subtitle,
                        trailing: row.command.shortcut?.displayString,
                        isEnabled: row.command.isEnabled,
                        isSelected: isSelected,
                        accessibilityText: Self.spoken(row.command)
                    )
                }
            }
        }
        .frame(width: 560, height: 380)
    }

    private func move(_ delta: Int) {
        model.moveSelection(by: delta)
        if let command = model.selectedRow?.command {
            PaletteRow.announce(Self.spoken(command))
        }
    }

    private func click(_ index: Int) {
        model.select(index)
        onRun()
    }

    /// "New Folder, File, Shift Command N" (", unavailable" when disabled) for VoiceOver.
    static func spoken(_ command: CommandDescriptor) -> String {
        var parts = [command.title]
        if let subtitle = command.subtitle {
            parts.append(subtitle)
        }
        if let shortcut = command.shortcut {
            parts.append(shortcut.spokenString)
        }
        if !command.isEnabled {
            parts.append(String(localized: "unavailable", bundle: .module))
        }
        return parts.joined(separator: ", ")
    }
}
