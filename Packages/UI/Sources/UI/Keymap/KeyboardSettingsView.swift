import AppKit
import Features
import SwiftUI

/// Settings ▸ Keyboard: every command grouped by category, its shortcuts, and controls to record,
/// remove and reset them, plus the preset and the `keymap.json` file.
public struct KeyboardSettingsView: View {
    @State private var model: KeyboardSettingsModel
    @State private var recorder = ShortcutRecorder()
    @State private var isConfirmingReset = false

    /// Creates the view on `store`.
    public init(store: KeymapStore) {
        _model = State(initialValue: KeyboardSettingsModel(store: store))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if !model.store.issues.isEmpty || model.store.saveError != nil {
                issues
            }
            List {
                ForEach(model.sections) { section in
                    Section(section.category.title) {
                        ForEach(section.rows) { row in
                            KeyboardSettingsRow(
                                row: row, model: model,
                                onRecord: { startRecording(row.command) }
                            )
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            footer
        }
        .padding()
        .frame(minWidth: 620, minHeight: 480)
        .onDisappear { stopRecording() }
    }

    private var header: some View {
        HStack {
            Picker(String(localized: "Keyboard style", bundle: .module), selection: Binding(
                get: { model.store.preset },
                set: { model.store.select($0) }
            )) {
                ForEach(KeymapPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .frame(maxWidth: 300)
            Spacer()
            TextField(String(localized: "Search commands or shortcuts", bundle: .module), text: $model.query)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)
        }
    }

    private var issues: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(model.store.issues.enumerated()), id: \.offset) { _, issue in
                Label(issue.localizedDescription, systemImage: "exclamationmark.triangle")
            }
            if let error = model.store.saveError {
                Label(
                    String(localized: "keymap.json can’t be saved: \(error)", bundle: .module),
                    systemImage: "exclamationmark.triangle"
                )
            }
        }
        .font(.caption)
        .foregroundStyle(.orange)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack {
            Button(String(localized: "Reveal keymap.json", bundle: .module)) {
                model.store.ensureFileExists()
                NSWorkspace.shared.activateFileViewerSelecting([model.store.fileURL])
            }
            Spacer()
            Text(String(localized: "Your changes stay on top of the keyboard style.", bundle: .module))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(String(localized: "Reset All…", bundle: .module)) { isConfirmingReset = true }
                .disabled(model.store.overrides.bindings.isEmpty)
        }
        .confirmationDialog(
            String(localized: "Reset all shortcuts to the keyboard style’s defaults?", bundle: .module),
            isPresented: $isConfirmingReset
        ) {
            Button(String(localized: "Reset All", bundle: .module), role: .destructive) { model.resetAll() }
        }
    }

    private func startRecording(_ command: KeymapCommand) {
        model.startRecording(command)
        recorder.start(
            onKey: { shortcut in
                recorder.stop()
                if let shortcut {
                    model.record(shortcut)
                } else {
                    model.rejectKey(for: command)
                }
            },
            onCancel: { stopRecording() }
        )
    }

    private func stopRecording() {
        recorder.stop()
        model.cancelRecording()
    }
}
