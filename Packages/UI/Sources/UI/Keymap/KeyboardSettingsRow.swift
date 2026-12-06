import Features
import SwiftUI

/// One command in Settings ▸ Keyboard: title, shortcut chips (each removable), record and reset.
struct KeyboardSettingsRow: View {
    let row: KeyboardSettingsModel.Row
    let model: KeyboardSettingsModel
    let onRecord: () -> Void

    private var isRecording: Bool {
        model.recording == row.command
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: row.command.info.symbol)
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(row.title)
                Spacer(minLength: 8)
                ForEach(row.shortcuts, id: \.self) { shortcut in
                    chip(shortcut)
                }
                recordButton
                Button {
                    model.reset(row.command)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .disabled(!row.isCustomized)
                .help(String(localized: "Reset to Default", bundle: .module))
                .accessibilityLabel(String(localized: "Reset \(row.title) to default", bundle: .module))
            }
            ForEach(messages, id: \.self) { message in
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }

    private var messages: [String] {
        row.conflicts + [model.notes[row.command]].compactMap(\.self)
    }

    private var recordButton: some View {
        let title = isRecording
            ? String(localized: "Type Shortcut…", bundle: .module)
            : String(localized: "Add", bundle: .module)
        return Button(title) {
            if isRecording {
                model.cancelRecording()
            } else {
                onRecord()
            }
        }
        .controlSize(.small)
        .accessibilityLabel(isRecording
            ? String(
                localized: "Recording a shortcut for \(row.title). Press keys, or Escape to cancel.",
                bundle: .module
            )
            : String(localized: "Add a shortcut to \(row.title)", bundle: .module))
    }

    private func chip(_ shortcut: KeyShortcut) -> some View {
        HStack(spacing: 2) {
            Text(shortcut.displayString)
                .font(.callout.monospaced())
            Button {
                model.remove(shortcut, from: row.command)
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(
                String(localized: "Remove \(shortcut.spokenString) from \(row.title)", bundle: .module)
            )
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
    }
}
