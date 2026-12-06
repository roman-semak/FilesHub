import Features
import SwiftUI

/// The Batch Rename sheet (⌃M): patterns, find & replace, case, counter, and a live preview.
/// Every control is a standard one, so Tab reaches all of them and VoiceOver reads their labels.
/// Return renames (only when the preview has no problems), Escape cancels.
struct BatchRenameSheet: View {
    /// `@Bindable` turns the observable model's properties into bindings for the text fields.
    @Bindable var model: BatchRenameModel
    let window: DualPaneViewModel
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "Rename \(model.items.count) Items", bundle: .module))
                .font(.headline)
            HStack(alignment: .top, spacing: 24) {
                patternFields
                optionFields
            }
            if let error = model.preview.error?.localizedDescription ?? model.loadError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(model.preview.error == nil ? Color.secondary : Color.red)
            }
            BatchRenamePreviewTable(rows: model.preview.rows)
                .frame(minHeight: 220)
            HStack {
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(model.preview.blockedCount > 0 ? Color.red : Color.secondary)
                Spacer()
                Button(String(localized: "Cancel", bundle: .module)) { window.dismissBatchRename() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Rename", bundle: .module)) {
                    Task { await window.confirmBatchRename(model) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canRename)
            }
        }
        .padding(20)
        .frame(minWidth: 720, idealWidth: 760, minHeight: 520)
        .onAppear { nameFocused = true }
    }

    // MARK: Patterns and find & replace

    private var patternFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                Text(String(localized: "Name:", bundle: .module))
                TextField(String(localized: "Name pattern", bundle: .module), text: $model.rules.namePattern)
                    .focused($nameFocused)
                tokenMenu { model.rules.namePattern += $0 }
            }
            GridRow {
                Text(String(localized: "Extension:", bundle: .module))
                TextField(String(localized: "Extension pattern", bundle: .module), text: $model.rules.extensionPattern)
                tokenMenu { model.rules.extensionPattern += $0 }
            }
            GridRow {
                Text(String(localized: "Find:", bundle: .module))
                TextField(String(localized: "Find", bundle: .module), text: $model.rules.replacement.find)
                    .gridCellColumns(2)
            }
            GridRow {
                Text(String(localized: "Replace with:", bundle: .module))
                TextField(String(localized: "Replace with", bundle: .module), text: $model.rules.replacement.replace)
                    .gridCellColumns(2)
            }
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                HStack {
                    Toggle(String(localized: "Regular expression", bundle: .module), isOn: isRegex)
                    Toggle(
                        String(localized: "Match case", bundle: .module),
                        isOn: $model.rules.replacement.caseSensitive
                    )
                }
                .gridCellColumns(2)
            }
        }
        .textFieldStyle(.roundedBorder)
        .frame(minWidth: 380)
    }

    private var isRegex: Binding<Bool> {
        Binding(
            get: { model.rules.replacement.mode == .regex },
            set: { model.rules.replacement.mode = $0 ? .regex : .plain }
        )
    }

    /// Appends a token to a pattern. SwiftUI's text field doesn't expose the caret, so tokens go
    /// at the end; the field stays editable for moving them.
    private func tokenMenu(insert: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(Self.tokens, id: \.token) { entry in
                Button(entry.title + "  " + entry.token) { insert(entry.token) }
            }
        } label: {
            Image(systemName: "plus.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(String(localized: "Insert Token", bundle: .module))
        .accessibilityLabel(String(localized: "Insert Token", bundle: .module))
    }

    private static var tokens: [(title: String, token: String)] {
        [
            (String(localized: "Name", bundle: .module), "[N]"),
            (String(localized: "Characters 1 to 3 of the name", bundle: .module), "[N1-3]"),
            (String(localized: "Extension", bundle: .module), "[E]"),
            (String(localized: "Counter", bundle: .module), "[C]"),
            (String(localized: "Counter from 10, step 5, 3 digits", bundle: .module), "[C:10:5:3]"),
            (String(localized: "Date modified", bundle: .module), "[D]"),
            (String(localized: "Time modified", bundle: .module), "[T]"),
            (String(localized: "Parent folder", bundle: .module), "[P]"),
            (String(localized: "Literal [", bundle: .module), "[["),
        ]
    }

    // MARK: Case and counter

    private var optionFields: some View {
        Form {
            Picker(String(localized: "Case:", bundle: .module), selection: $model.rules.caseChange) {
                ForEach(CaseChange.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker(String(localized: "Apply to:", bundle: .module), selection: $model.rules.scope) {
                ForEach(RenameScope.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .help(String(localized: "Where find & replace and the case change apply", bundle: .module))
            LabeledContent(String(localized: "Counter:", bundle: .module)) {
                HStack(spacing: 6) {
                    numberField(String(localized: "Start", bundle: .module), value: $model.rules.counter.start)
                    numberField(String(localized: "Step", bundle: .module), value: $model.rules.counter.step)
                    numberField(String(localized: "Digits", bundle: .module), value: digits)
                }
            }
        }
        .frame(width: 280)
    }

    private var digits: Binding<Int> {
        Binding(
            get: { model.rules.counter.width },
            set: { model.rules.counter.width = min(CounterSettings.maxWidth, max(1, $0)) }
        )
    }

    private func numberField(_ title: String, value: Binding<Int>) -> some View {
        TextField(title, value: value, format: .number)
            .textFieldStyle(.roundedBorder)
            .frame(width: 56)
            .help(title)
            .accessibilityLabel(String(localized: "Counter \(title)", bundle: .module))
    }

    private var summary: String {
        let preview = model.preview
        if model.isLoading {
            return String(localized: "Checking the folder…", bundle: .module)
        }
        if preview.blockedCount > 0 {
            return String(localized: "\(preview.blockedCount) names have problems", bundle: .module)
        }
        return String(localized: "\(preview.changedCount) of \(preview.rows.count) names change", bundle: .module)
    }
}

extension CaseChange {
    /// The picker title.
    var title: String {
        switch self {
        case .unchanged: String(localized: "Unchanged", bundle: .module)
        case .lower: String(localized: "lower case", bundle: .module)
        case .upper: String(localized: "UPPER CASE", bundle: .module)
        case .title: String(localized: "Title Case", bundle: .module)
        case .firstLetter: String(localized: "First letter upper case", bundle: .module)
        }
    }
}

extension RenameScope {
    /// The picker title.
    var title: String {
        switch self {
        case .name: String(localized: "Name", bundle: .module)
        case .ext: String(localized: "Extension", bundle: .module)
        case .both: String(localized: "Name and extension", bundle: .module)
        }
    }
}
