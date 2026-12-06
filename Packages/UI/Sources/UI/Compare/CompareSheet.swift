import Features
import SwiftUI

/// The Compare Folders sheet: options, the result tree, the sync preview and the run button.
///
/// Keyboard: ⌘R compares again, ⌘D toggles "differences only", ⌘↩ synchronizes, Esc stops a
/// running compare or sync (or closes), Tab moves between the controls and both lists.
struct CompareSheet: View {
    @Bindable var model: CompareModel
    let onClose: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            CompareOptionsBar(model: model)
            statusLine
            VSplitView {
                CompareOutlineView(entries: model.tree, version: model.treeVersion)
                    .frame(minHeight: 180)
                SyncSection(model: model)
                    .frame(minHeight: 170)
                    .padding(.top, 8)
            }
            footer
        }
        .padding()
        .frame(minWidth: 900, idealWidth: 1100, minHeight: 600, idealHeight: 760)
        .onAppear {
            if model.phase == .idle {
                model.compare()
            }
        }
        .confirmationDialog(
            String(localized: "Delete items permanently?", bundle: .module),
            isPresented: $model.confirmsPermanentDeletion
        ) {
            Button(String(localized: "Delete Permanently and Synchronize", bundle: .module), role: .destructive) {
                model.runSync()
            }
            Button(String(localized: "Cancel", bundle: .module), role: .cancel) {}
        } message: {
            let count = model.plan?.totals.permanentDeletions ?? 0
            Text(String(
                localized: "\(count) items can’t go to the Trash on this server and will be deleted permanently.",
                bundle: .module
            ))
        }
    }

    private var header: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
            GridRow {
                Text(String(localized: "Left:", bundle: .module)).foregroundStyle(.secondary)
                Text(model.leftTitle).lineLimit(1).truncationMode(.middle)
            }
            GridRow {
                Text(String(localized: "Right:", bundle: .module)).foregroundStyle(.secondary)
                Text(model.rightTitle).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.headline)
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            switch model.phase {
            case .idle:
                Text("")
            case let .comparing(progress):
                ProgressView().controlSize(.small)
                Text(String(
                    localized: "Comparing… \(progress.entries) items in \(progress.folders) folders",
                    bundle: .module
                ))
            case .compared:
                Text(summaryText)
            case let .syncing(done, total):
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .frame(width: 160)
                Text(String(localized: "Synchronizing… \(done) of \(total) operations", bundle: .module))
            case let .failed(message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message)
            }
            if let message = model.syncMessage, !model.isBusy {
                Text(message).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private var summaryText: String {
        guard let summary = model.result?.summary else { return "" }
        if summary.differences == 0 {
            return String(localized: "The folders are the same (\(summary.same) items).", bundle: .module)
        }
        return String(
            localized: """
            Same: \(summary.same) · Left only: \(summary.leftOnly) · Right only: \(summary.rightOnly) · \
            Newer left: \(summary.leftNewer) · Newer right: \(summary.rightNewer) · \
            Different: \(summary.differs + summary.typeMismatch) · Errors: \(summary.errors)
            """,
            bundle: .module
        )
    }

    private var footer: some View {
        HStack {
            Toggle(String(localized: "Show differences only", bundle: .module), isOn: $model.showsDifferencesOnly)
                .keyboardShortcut("d")
            Spacer()
            if model.isBusy {
                Button(String(localized: "Stop", bundle: .module)) { model.cancel() }
                    .keyboardShortcut(.cancelAction)
            } else {
                Button(String(localized: "Close", bundle: .module)) { onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            Button(String(localized: "Synchronize…", bundle: .module)) { model.synchronize() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canSynchronize)
        }
    }
}
