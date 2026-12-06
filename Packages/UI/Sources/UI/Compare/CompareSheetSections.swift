import Features
import SwiftUI

/// Compare options: mode, date tolerance, hidden files, exclude patterns, and the Compare button.
struct CompareOptionsBar: View {
    @Bindable var model: CompareModel

    var body: some View {
        HStack(spacing: 12) {
            Picker(String(localized: "Compare by", bundle: .module), selection: $model.options.mode) {
                ForEach(CompareMode.allCases, id: \.self) { mode in
                    Text(CompareLabels.title(mode)).tag(mode)
                }
            }
            .fixedSize()
            if model.options.mode != .nameOnly {
                Stepper(value: $model.options.dateTolerance, in: 0 ... 3600, step: 1) {
                    Text(String(localized: "Date tolerance: \(Int(model.options.dateTolerance)) s", bundle: .module))
                }
                .help(String(
                    localized: "Dates this close count as equal (FAT, FTP and S3 round modification times).",
                    bundle: .module
                ))
            }
            Toggle(String(localized: "Hidden files", bundle: .module), isOn: $model.options.includeHidden)
            TextField(
                String(localized: "Exclude", bundle: .module),
                text: $model.excludeText,
                prompt: Text(String(localized: "Exclude, e.g. *.tmp; .git", bundle: .module))
            )
            .frame(minWidth: 160)
            .onSubmit { model.compare() }
            Button(String(localized: "Compare", bundle: .module)) { model.compare() }
                .keyboardShortcut("r")
                .disabled(model.isBusy)
        }
        .disabled(isSyncing)
    }

    private var isSyncing: Bool {
        if case .syncing = model.phase {
            return true
        }
        return false
    }
}

/// Sync mode, direction, the preview of steps and their totals.
struct SyncSection: View {
    @Bindable var model: CompareModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Picker(String(localized: "Sync", bundle: .module), selection: $model.syncMode) {
                    ForEach(SyncMode.allCases, id: \.self) { mode in
                        Text(CompareLabels.title(mode)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                Picker(String(localized: "Direction", bundle: .module), selection: $model.direction) {
                    ForEach(SyncDirection.allCases, id: \.self) { direction in
                        Text(CompareLabels.title(direction)).tag(direction)
                    }
                }
                .fixedSize()
                .disabled(model.syncMode == .twoWay)
                Text(CompareLabels.help(model.syncMode))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .disabled(model.isBusy)
            SyncActionsTable(
                plan: model.plan,
                version: model.planVersion,
                isEnabled: !model.isBusy,
                onToggle: { model.toggleIncluded($0) }
            )
            Text(totalsText)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var totalsText: String {
        guard let plan = model.plan else { return "" }
        let totals = plan.totals
        let bytes = totals.bytes.formatted(.byteCount(style: .file))
        var parts = [String(localized: "To copy: \(totals.copies) (\(bytes))", bundle: .module)]
        if totals.trash > 0 {
            parts.append(String(localized: "To Trash: \(totals.trash)", bundle: .module))
        }
        if totals.permanentDeletions > 0 {
            parts.append(String(localized: "To delete permanently: \(totals.permanentDeletions)", bundle: .module))
        }
        if !plan.conflicts.isEmpty {
            parts.append(String(localized: "Not synchronized: \(plan.conflicts.count)", bundle: .module))
        }
        return parts.joined(separator: " · ")
    }
}
