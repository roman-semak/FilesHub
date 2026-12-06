import Core
import Features
import SwiftUI

/// The search window (⌥F7 / ⌘F): a form, the streaming results and a status line.
///
/// Keys: Return in a field or ⌘Return searches; Return or double-click on a result reveals it in its
/// folder (⌘R does too); ⇧⌘Return shows all results in the pane as a read-only folder; Esc stops a
/// running search, or closes the window when nothing runs.
struct SearchSheet: View {
    @Bindable var model: SearchModel
    let onReveal: @MainActor (SearchHit) -> Void
    let onShowResults: @MainActor () -> Void
    let onClose: @MainActor () -> Void
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Search in “\(model.root.string)”", bundle: .module))
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            fields
            SearchOptionsView(form: $model.form)
            SearchResultsTable(
                hits: model.hits,
                runID: model.runID,
                root: model.root,
                selection: model.selection,
                onSelect: { model.selection = $0 },
                onReveal: onReveal
            )
            .frame(minHeight: 200)
            .border(Color(nsColor: .separatorColor))
            status
            buttons
        }
        .padding(16)
        .frame(minWidth: 720, idealWidth: 820, minHeight: 520, idealHeight: 600)
        .onAppear { nameFocused = true }
    }

    private var fields: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            GridRow {
                Text(String(localized: "Name:", bundle: .module))
                TextField(String(localized: "Any name", bundle: .module), text: $model.form.name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit { model.start() }
                    .accessibilityLabel(String(localized: "File name", bundle: .module))
                Picker(String(localized: "Match", bundle: .module), selection: $model.form.nameMode) {
                    Text(String(localized: "Contains", bundle: .module)).tag(NamePattern.Mode.substring)
                    Text(String(localized: "Wildcards", bundle: .module)).tag(NamePattern.Mode.glob)
                    Text(String(localized: "Regex", bundle: .module)).tag(NamePattern.Mode.regex)
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(String(localized: "Name match mode", bundle: .module))
                Toggle(String(localized: "Match case", bundle: .module), isOn: $model.form.nameCaseSensitive)
            }
            GridRow {
                Text(String(localized: "Text:", bundle: .module))
                TextField(String(localized: "Text inside files (optional)", bundle: .module), text: $model.form.content)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.start() }
                    .accessibilityLabel(String(localized: "Text inside files", bundle: .module))
                Toggle(String(localized: "Regex", bundle: .module), isOn: $model.form.contentIsRegex)
                Toggle(String(localized: "Match case", bundle: .module), isOn: $model.form.contentCaseSensitive)
            }
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if model.phase == .searching {
                    ProgressView().controlSize(.small)
                }
                Text(statusText)
            }
            if let engineText {
                Text(engineText).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private var buttons: some View {
        HStack {
            Button(String(localized: "Reveal in Folder", bundle: .module)) {
                if let hit = model.selection.flatMap(model.hit(at:)) {
                    onReveal(hit)
                }
            }
            .keyboardShortcut("r")
            .disabled(model.selection == nil)
            Button(String(localized: "Show All in Pane", bundle: .module)) { onShowResults() }
                // The same key as the menu item (Commands ▸ Show Search Results in Pane): a sheet
                // has its own key window, so the menu doesn't see the window's focused values here.
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(model.phase == .searching || model.hits.isEmpty)
                .help(String(localized: "Show the results as a folder in the pane", bundle: .module))
            Spacer()
            if model.phase == .searching {
                Button(String(localized: "Stop", bundle: .module)) { model.stop() }
                    .keyboardShortcut(.cancelAction)
            } else {
                Button(String(localized: "Close", bundle: .module)) { onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            Button(String(localized: "Search", bundle: .module)) { model.start() }
                .keyboardShortcut(.return, modifiers: .command)
        }
    }

    private var statusText: String {
        let count = model.hits.count
        return switch model.phase {
        case .idle: String(localized: "Enter a name or text, then press Return.", bundle: .module)
        case .searching: String(localized: "Searching… \(count) found", bundle: .module)
        case .finished: String(localized: "\(count) found", bundle: .module)
        case .stopped: String(localized: "Stopped. \(count) found", bundle: .module)
        case let .failed(message): message
        }
    }

    private var engineText: String? {
        guard let engine = model.engine else { return nil }
        let name = String(localized: "Engine: \(engine.localizedName)", bundle: .module)
        guard let fallback = model.fallback else { return name }
        return "\(name). \(fallback.localizedDescription)"
    }
}
