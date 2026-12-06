import Core
import SwiftUI

/// The dialog for the window's current ``OperationPrompt``.
struct OperationPromptSheet: View {
    let prompt: OperationPrompt
    let model: DualPaneViewModel
    @State private var text = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch prompt {
            case let .transfer(draft):
                transfer(draft)
            case let .name(draft):
                name(draft)
            case let .deletion(draft):
                deletion(draft)
            case let .moveWarning(draft):
                moveWarning(draft)
            case let .archive(draft):
                CreateArchiveForm(draft: draft, model: model)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            switch prompt {
            case let .transfer(draft): text = draft.destinationPath
            case let .name(draft): text = draft.name
            case .deletion, .moveWarning, .archive: break
            }
            isFieldFocused = true
        }
    }

    // MARK: Copy / move

    @ViewBuilder
    private func transfer(_ draft: TransferDraft) -> some View {
        Text(Self.transferTitle(draft)).font(.headline)
        TextField(String(localized: "Destination", bundle: .module), text: $text)
            .textFieldStyle(.roundedBorder)
            .focused($isFieldFocused)
            .onSubmit { confirm(draft) }
        if draft.isCopyThenDelete {
            copyThenDeleteNote
        }
        errorText(draft.error)
        buttons(confirmTitle: draft.isMove
            ? String(localized: "Move", bundle: .module)
            : String(localized: "Copy", bundle: .module)) { confirm(draft) }
    }

    static func transferTitle(_ draft: TransferDraft) -> String {
        if draft.items.count == 1 {
            let name = draft.items[0].name
            return draft.isMove
                ? String(localized: "Move “\(name)” to:", bundle: .module)
                : String(localized: "Copy “\(name)” to:", bundle: .module)
        }
        let count = draft.items.count
        return draft.isMove
            ? String(localized: "Move \(count) items to:", bundle: .module)
            : String(localized: "Copy \(count) items to:", bundle: .module)
    }

    private func confirm(_ draft: TransferDraft) {
        Task { await model.confirmTransfer(draft, destination: text) }
    }

    // MARK: Names

    @ViewBuilder
    private func name(_ draft: NameDraft) -> some View {
        Text(Self.nameTitle(draft)).font(.headline)
        TextField(String(localized: "Name", bundle: .module), text: $text)
            .textFieldStyle(.roundedBorder)
            .focused($isFieldFocused)
            .onSubmit { confirm(draft) }
        if draft.isCopyThenDelete {
            copyThenDeleteNote
        }
        errorText(draft.error)
        buttons(confirmTitle: Self.nameButton(draft)) { confirm(draft) }
    }

    static func nameTitle(_ draft: NameDraft) -> String {
        switch draft.purpose {
        case .newFolder: String(localized: "New Folder", bundle: .module)
        case .newFile: String(localized: "New File", bundle: .module)
        case let .rename(item): String(localized: "Rename “\(item.name)”", bundle: .module)
        }
    }

    private static func nameButton(_ draft: NameDraft) -> String {
        if case .rename = draft.purpose {
            return String(localized: "Rename", bundle: .module)
        }
        return String(localized: "Create", bundle: .module)
    }

    private func confirm(_ draft: NameDraft) {
        Task { await model.confirmName(draft, name: text) }
    }

    // MARK: Delete

    @ViewBuilder
    private func deletion(_ draft: DeletionDraft) -> some View {
        Label {
            Text(Self.deletionTitle(draft)).font(.headline)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
        Text(draft.trashUnavailable
            ? String(
                localized: "This location has no Trash. The items will be deleted immediately. You can’t undo this.",
                bundle: .module
            )
            : String(localized: "The items will be deleted immediately. You can’t undo this.", bundle: .module))
            .font(.callout)
            .foregroundStyle(.secondary)
        HStack {
            Spacer()
            // Cancel is the default button: Return must never delete data by accident.
            Button(String(localized: "Cancel", bundle: .module)) { model.dismissPrompt() }
                .keyboardShortcut(.defaultAction)
            Button(String(localized: "Delete", bundle: .module), role: .destructive) {
                Task { await model.confirmDeletion(draft) }
            }
        }
    }

    static func deletionTitle(_ draft: DeletionDraft) -> String {
        draft.items.count == 1
            ? String(localized: "Delete “\(draft.items[0].name)” permanently?", bundle: .module)
            : String(localized: "Delete \(draft.items.count) items permanently?", bundle: .module)
    }

    // MARK: Moves that copy and delete

    @ViewBuilder
    private func moveWarning(_ draft: MoveWarningDraft) -> some View {
        Label {
            Text(Self.moveWarningTitle(draft)).font(.headline)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        copyThenDeleteNote
        // Return confirms (the user asked for the move), Escape cancels; nothing is lost either way.
        buttons(confirmTitle: String(localized: "Move", bundle: .module)) {
            Task { await model.confirmMoveWarning(draft) }
        }
    }

    static func moveWarningTitle(_ draft: MoveWarningDraft) -> String {
        let items = draft.transfer.items
        return items.count == 1
            ? String(localized: "Move “\(items[0].name)”?", bundle: .module)
            : String(localized: "Move \(items.count) items?", bundle: .module)
    }

    private var copyThenDeleteNote: some View {
        Label(
            String(localized: "This server can’t move files directly: they are copied, then deleted.", bundle: .module)
                + " " + String(localized: "If it stops midway, some items can be in both places.", bundle: .module),
            systemImage: "info.circle"
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Parts

    @ViewBuilder
    private func errorText(_ error: String?) -> some View {
        if let error {
            Text(error).font(.callout).foregroundStyle(.red)
        }
    }

    private func buttons(confirmTitle: String, confirm: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            Button(String(localized: "Cancel", bundle: .module)) { model.dismissPrompt() }
                .keyboardShortcut(.cancelAction)
            Button(confirmTitle, action: confirm)
                .keyboardShortcut(.defaultAction)
        }
    }
}
