import Core
import Foundation
import Operations
import SwiftUI

/// The sheet for the first question an operation is waiting on.
struct OperationQuestionSheet: View {
    let question: OperationQuestion
    let center: OperationsCenter
    @State private var applyToAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch question.kind {
            case let .conflict(conflict):
                conflictBody(conflict)
            case let .failure(failure):
                failureBody(failure)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    // MARK: Conflict

    @ViewBuilder
    private func conflictBody(_ conflict: Conflict) -> some View {
        Label {
            Text(String(
                localized: "An item named “\(conflict.existing.name)” already exists in this location.",
                bundle: .module
            ))
            .font(.headline)
        } icon: {
            Image(systemName: "doc.on.doc").foregroundStyle(.orange)
        }
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            describe(String(localized: "Existing:", bundle: .module), conflict.existing)
            describe(String(localized: "New:", bundle: .module), conflict.source)
        }
        .font(.callout)
        if !conflict.canReplace {
            Text(String(localized: "A file and a folder can’t replace each other.", bundle: .module))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        Toggle(String(localized: "Apply to all", bundle: .module), isOn: $applyToAll)
        HStack {
            Button(String(localized: "Stop", bundle: .module), role: .cancel) { answer(.stop) }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button(String(localized: "Skip", bundle: .module)) { answer(.skip) }
            Button(String(localized: "Keep Both", bundle: .module)) { answer(.keepBoth) }
            Button(String(localized: "Replace", bundle: .module)) { answer(.replace) }
                .disabled(!conflict.canReplace)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func describe(_ label: String, _ item: FileItem) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text([
                item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) },
                item.modified?.formatted(date: .abbreviated, time: .shortened),
            ].compactMap(\.self).joined(separator: ", "))
        }
    }

    private func answer(_ action: ConflictDecision.Action) {
        center.answer(question.id, with: ConflictDecision(action, applyToAll: applyToAll))
    }

    // MARK: Failure

    @ViewBuilder
    private func failureBody(_ failure: ItemFailure) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "“\(failure.path.name)” couldn’t be processed.", bundle: .module))
                    .font(.headline)
                Text(failure.error.localizedDescription)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
        }
        Toggle(String(localized: "Skip all errors", bundle: .module), isOn: $applyToAll)
        HStack {
            Button(String(localized: "Stop", bundle: .module), role: .cancel) { fail(.stop) }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button(String(localized: "Skip", bundle: .module)) { fail(.skip) }
            Button(String(localized: "Try Again", bundle: .module)) { fail(.retry) }
                .keyboardShortcut(.defaultAction)
        }
    }

    private func fail(_ action: FailureDecision.Action) {
        center.answer(question.id, with: FailureDecision(action, applyToAll: applyToAll))
    }
}

extension View {
    /// Shows the operations' questions and failures of `center` on this window.
    func operationsSheets(_ center: OperationsCenter) -> some View {
        sheet(item: Binding(get: { center.questions.first }, set: { _ in })) { question in
            OperationQuestionSheet(question: question, center: center)
                // Only an answer closes it: the operation is waiting for one.
                .interactiveDismissDisabled()
                .id(question.id)
        }
        .alert(
            String(localized: "The operation couldn’t be completed.", bundle: .module),
            isPresented: Binding(
                get: { center.failureMessage != nil },
                set: {
                    if !$0 {
                        center.failureMessage = nil
                    }
                }
            ),
            actions: {},
            message: { Text(center.failureMessage ?? "") }
        )
    }
}
