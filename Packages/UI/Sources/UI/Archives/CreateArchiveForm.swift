import SwiftUI
import VFS

/// The Create Archive dialog (⌥F5): name, format, and which folder receives the archive.
struct CreateArchiveForm: View {
    let draft: ArchiveDraft
    let model: DualPaneViewModel
    @State private var name = ""
    @State private var format = ArchiveFormat.zip
    @State private var toOtherPane = true
    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.title(draft)).font(.headline)
            HStack {
                TextField(String(localized: "Archive name", bundle: .module), text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($isNameFocused)
                    .onSubmit(confirm)
                Picker(String(localized: "Format", bundle: .module), selection: $format) {
                    ForEach(ArchiveFormat.allCases, id: \.self) { format in
                        Text(verbatim: "." + format.fileExtension).tag(format)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(String(localized: "Archive format", bundle: .module))
            }
            if draft.otherFolder != nil, draft.sameFolder != nil {
                Picker(String(localized: "Put the archive in", bundle: .module), selection: $toOtherPane) {
                    Text(String(localized: "The other pane’s folder", bundle: .module)).tag(true)
                    Text(String(localized: "This folder", bundle: .module)).tag(false)
                }
                .pickerStyle(.radioGroup)
            }
            if let destination = current.destination {
                Text(destination.path.string)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(destination.path.string)
            }
            if let error = draft.error {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button(String(localized: "Cancel", bundle: .module)) { model.dismissPrompt() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Create", bundle: .module), action: confirm)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear {
            name = draft.name
            format = draft.format
            toOtherPane = draft.toOtherPane
            isNameFocused = true
        }
    }

    /// The draft with what the user has chosen so far.
    private var current: ArchiveDraft {
        var draft = draft
        draft.name = name
        draft.format = format
        draft.toOtherPane = toOtherPane
        return draft
    }

    private func confirm() {
        let draft = current
        Task { await model.confirmArchive(draft) }
    }

    static func title(_ draft: ArchiveDraft) -> String {
        draft.items.count == 1
            ? String(localized: "Create an archive of “\(draft.items[0].name)”", bundle: .module)
            : String(localized: "Create an archive of \(draft.items.count) items", bundle: .module)
    }
}
