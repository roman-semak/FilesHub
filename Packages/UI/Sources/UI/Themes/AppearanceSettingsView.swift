import AppKit
import Features
import SwiftUI

/// Settings ▸ Appearance: pick a theme, duplicate, edit or delete user themes, and open the
/// Themes folder. Picking applies at once; edits are saved shortly after each change.
struct AppearanceSettingsView: View {
    let controller: ThemeController
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    private var store: ThemeStore {
        controller.store
    }

    var body: some View {
        Form {
            Section {
                themePicker
                actions
                if let issue = store.issues.first {
                    issuesNote(first: issue)
                }
                if let message = errorMessage ?? store.saveError?.errorDescription {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            Section(String(localized: "Preview", bundle: .module)) {
                ThemePreview(theme: controller.paneTheme)
            }
            if !store.selectedTheme.isBuiltIn {
                ThemeEditorView(store: store, theme: store.selectedTheme)
            } else {
                Text(String(localized: "Built-in themes use system colors. Duplicate one to edit it.", bundle: .module))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await controller.reload() }
        // Pending edits are written when the tab goes away, not only after the save delay.
        .onDisappear { Task { await store.flush() } }
        .confirmationDialog(
            String(localized: "Delete the theme “\(store.selectedTheme.name)”?", bundle: .module),
            isPresented: $isConfirmingDelete
        ) {
            Button(String(localized: "Move to Trash", bundle: .module), role: .destructive, action: deleteSelected)
        } message: {
            Text(String(localized: "The theme file is moved to the Trash.", bundle: .module))
        }
    }

    private var themePicker: some View {
        Picker(String(localized: "Theme", bundle: .module), selection: Binding(
            get: { store.selectedID },
            set: { store.select($0) }
        )) {
            ForEach(Theme.builtIns) { Text($0.name).tag($0.id) }
            if !store.userThemes.isEmpty {
                Divider()
                ForEach(store.userThemes) { Text($0.name).tag($0.id) }
            }
        }
    }

    private var actions: some View {
        HStack {
            Button(String(localized: "Duplicate", bundle: .module), action: duplicateSelected)
                .help(String(localized: "Make an editable copy of this theme", bundle: .module))
            Button(String(localized: "Delete…", bundle: .module)) { isConfirmingDelete = true }
                .disabled(store.selectedTheme.isBuiltIn)
            Spacer()
            Button(String(localized: "Reveal Themes Folder", bundle: .module), action: revealFolder)
        }
    }

    private func issuesNote(first issue: ThemeIssue) -> some View {
        Label {
            Text(store.issues.count == 1
                ? issue.message
                : String(
                    localized: "\(store.issues.count) theme files were skipped. \(issue.message)",
                    bundle: .module
                ))
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        .font(.caption)
    }

    private func duplicateSelected() {
        Task {
            do {
                let copy = try await store.duplicate(store.selectedTheme)
                store.select(copy.id)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteSelected() {
        let id = store.selectedID
        Task {
            do {
                try await store.delete(id: id)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func revealFolder() {
        Task {
            do {
                let folder = try await store.prepareDirectory()
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
