import AppKit
import Features
import SwiftUI

/// The Uninstall App review sheet: the app and its leftovers grouped by `Library` folder, each with
/// a checkbox and its size. Nothing happens until the user confirms "Move to Trash"; Escape cancels.
/// The Trash button is deliberately not the default button (HIG: Return must not start a
/// destructive action), and it asks once more before running.
struct UninstallerSheet: View {
    /// `@Bindable` turns the observable model's properties into bindings (the confirmation).
    @Bindable var model: UninstallerModel
    let window: DualPaneViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            list
                .frame(minHeight: 260)
            if let error = model.scanError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            footer
        }
        .padding(20)
        .frame(minWidth: 620, idealWidth: 680, minHeight: 460)
        .confirmationDialog(
            String(localized: "Move \(model.checkedCount) items to the Trash?", bundle: .module),
            isPresented: $model.isConfirming
        ) {
            Button(String(localized: "Move to Trash", bundle: .module), role: .destructive) {
                Task { await window.confirmUninstall(model) }
            }
            Button(String(localized: "Cancel", bundle: .module), role: .cancel) {}
        } message: {
            Text(String(localized: "You can put them back from the Trash, or with Undo.", bundle: .module))
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            // The generic app icon: no disk access on the main actor.
            Image(nsImage: NSWorkspace.shared.icon(for: .applicationBundle))
                .resizable()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Uninstall “\(model.app.name)”", bundle: .module))
                    .font(.headline)
                Text([model.app.version, model.app.bundleIdentifier].compactMap(\.self).joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var list: some View {
        // A plain stack, not a file pane: an app leaves dozens of items at most.
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4, pinnedViews: .sectionHeaders) {
                UninstallerRow(
                    model: model,
                    url: model.app.url,
                    title: model.app.url.path,
                    match: nil,
                    isRemovable: true
                )
                if model.isScanning {
                    ProgressView(String(localized: "Looking for leftovers…", bundle: .module))
                        .controlSize(.small)
                        .padding(.top, 8)
                } else if model.leftovers.isEmpty {
                    Text(String(localized: "No leftovers found.", bundle: .module))
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
                ForEach(model.groups) { group in
                    Section {
                        ForEach(group.items) { item in
                            UninstallerRow(
                                model: model, url: item.url, title: item.url.lastPathComponent,
                                match: item.match, isRemovable: item.isRemovable
                            )
                        }
                    } header: {
                        Text(group.location.displayPath)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                            .background(.background)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private var footer: some View {
        HStack {
            Text(summary)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Button(String(localized: "Cancel", bundle: .module)) { window.dismissUninstaller() }
                .keyboardShortcut(.cancelAction)
            Button(String(localized: "Move to Trash…", bundle: .module)) { model.isConfirming = true }
                .disabled(model.isScanning || model.checkedCount == 0)
                .accessibilityHint(String(
                    localized: "Asks before moving the checked items to the Trash.",
                    bundle: .module
                ))
        }
    }

    private var summary: String {
        let size = model.checkedSize.formatted(.byteCount(style: .file))
        return model.areSizesComplete
            ? String(localized: "\(model.checkedCount) items selected, \(size)", bundle: .module)
            : String(localized: "\(model.checkedCount) items selected, at least \(size)", bundle: .module)
    }
}

/// One checkbox row: name, "probable" badge or "needs admin" note, and size.
private struct UninstallerRow: View {
    let model: UninstallerModel
    let url: URL
    let title: String
    let match: LeftoverMatch?
    let isRemovable: Bool

    var body: some View {
        Toggle(isOn: Binding(get: { model.isChecked(url) }, set: { model.setChecked($0, for: url) })) {
            HStack(spacing: 6) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if match == .probable {
                    Text(String(localized: "Probable", bundle: .module))
                        .font(.caption)
                        .padding(.horizontal, 5)
                        .background(.yellow.opacity(0.3), in: Capsule())
                        .help(String(localized: "Matched by name only. It may belong to another app.", bundle: .module))
                }
                if !isRemovable {
                    Text(String(localized: "Needs admin — not removed", bundle: .module))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(sizeText)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .disabled(!isRemovable)
        .accessibilityLabel(accessibilityText)
    }

    private var sizeText: String {
        model.sizes[url].map { $0.formatted(.byteCount(style: .file)) } ?? "…"
    }

    private var accessibilityText: String {
        var parts = [title, sizeText]
        if match == .probable {
            parts.append(String(localized: "Probable match, may belong to another app", bundle: .module))
        }
        if !isRemovable {
            parts.append(String(localized: "Needs admin — not removed", bundle: .module))
        }
        return parts.joined(separator: ", ")
    }
}
