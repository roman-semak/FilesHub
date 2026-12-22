import AppKit
import Core
import Features
import SwiftUI

/// One pane: current path, the file table, a status bar and an error overlay.
struct PaneView: View {
    let model: PaneViewModel
    let isActive: Bool
    let title: String
    let onCommand: @MainActor (KeymapCommand) -> Void
    /// The active keymap.
    var keymap = Keymap.standard
    let onActivate: @MainActor () -> Void
    /// The lines of the right-click menu; the flag says whether the click was on a row.
    var contextMenu: @MainActor (_ onItem: Bool) -> [ContextMenuEntry] = { _ in [] }
    var onDrop: @MainActor (FilePasteboard.Content, VFSPath, DropDecision) -> Bool = { _, _, _ in false }
    /// A name typed in place was committed.
    var onRename: @MainActor (RenameSession, String) -> Void = { _, _ in }
    /// The app's themes. Optional in the environment, so previews and tests work without one.
    @Environment(ThemeController.self) private var themes: ThemeController?

    var body: some View {
        let theme = themes?.paneTheme ?? .standard
        content(theme: theme)
    }

    private func content(theme: PaneTheme) -> some View {
        VStack(spacing: 0) {
            header(theme: theme)
            Divider()
            parentRow(theme: theme)
            ZStack {
                if model.viewSettings.mode.usesTiles {
                    PaneIconView(
                        snapshot: model.snapshot,
                        selectedPaths: model.selectedPaths,
                        cursor: model.cursor,
                        selectionRequest: model.selectionRequest,
                        quickLookRequest: model.quickLookRequest,
                        root: model.path,
                        annotations: model.annotations,
                        theme: theme,
                        mode: model.viewSettings.mode,
                        size: model.viewSettings.zoom,
                        isActive: isActive,
                        accessibilityLabel: title,
                        actions: tableActions
                    )
                } else {
                    PaneTableView(
                        snapshot: model.snapshot,
                        selectedPaths: model.selectedPaths,
                        cursor: model.cursor,
                        selectionRequest: model.selectionRequest,
                        quickLookRequest: model.quickLookRequest,
                        renaming: model.renaming,
                        root: model.path,
                        isFlat: model.isResultsList,
                        expandedPaths: model.expandedPaths,
                        annotations: model.annotations,
                        gitStatus: model.gitStatus,
                        // The list's zoom is a font scale; the tiles read their size themselves.
                        theme: theme.scaled(by: model.viewSettings.size(in: .list)),
                        sortOrder: model.sortOrder,
                        isActive: isActive,
                        accessibilityLabel: title,
                        actions: tableActions
                    )
                }
                if let error = model.error {
                    PaneErrorView(error: error, retry: model.reload)
                }
            }
            Divider()
            statusBar
        }
    }

    /// What both kinds of view (table and tiles) call back into.
    private var tableActions: PaneTableActions {
        PaneTableActions(
            onSelect: { model.userDidSelect($0, cursor: $1) },
            onOpen: { model.open($0) },
            onSort: { model.sortOrder = $0 },
            onCommand: onCommand,
            keymap: keymap,
            onFocus: onActivate,
            contextMenu: contextMenu,
            previewURL: { model.previewURL?($0) },
            onToggleExpanded: { model.toggleExpanded($0) },
            onRename: { session, name in
                if let name {
                    onRename(session, name)
                } else {
                    model.endRename(session)
                }
            },
            providerID: model.operationProvider.id,
            onDrop: onDrop
        )
    }

    private func header(theme: PaneTheme) -> some View {
        PathBar(
            path: model.path,
            locationName: model.locationName,
            isArchive: model.isInArchive,
            isResults: model.isResultsList,
            isActive: isActive,
            onExitArchive: { model.perform(.exitArchive) },
            theme: theme,
            onNavigate: { folder, child in
                onActivate()
                model.navigate(to: folder, selecting: child)
            }
        )
    }

    /// The `..` row over an archive's list (nothing in other panes).
    @ViewBuilder
    private func parentRow(theme: PaneTheme) -> some View {
        if model.isInArchive {
            ParentFolderRow(archiveName: model.locationName ?? "", path: model.path, theme: theme) { model.goUp() }
            Divider()
        }
    }

    private var statusBar: some View {
        HStack(spacing: 6) {
            Text(String(localized: "\(model.snapshot.rows.count) items", bundle: .module))
            if model.isLoading {
                ProgressView().controlSize(.mini)
                Text(String(localized: "Loading…", bundle: .module))
            } else if model.isCalculatingSizes {
                ProgressView().controlSize(.mini)
                Text(String(localized: "Calculating sizes…", bundle: .module))
            }
            Spacer()
            PaneViewControls(model: model)
            if model.isResultsList, let folder = model.cursorItem?.path.parent {
                // Where the highlighted result lives; the rows only show file names.
                Text(folder.string)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folder.string)
            }
            if let branch = model.gitStatus?.branch {
                GitBranchLabel(branch: branch)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }
}

/// Shown over the table when a folder can't be listed.
struct PaneErrorView: View {
    let error: PaneError
    let retry: @MainActor () -> Void

    /// Deep link to System Settings → Privacy & Security → Full Disk Access.
    private static let fullDiskAccessURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(error.message)
                .multilineTextAlignment(.center)
            if error.isPermissionDenied {
                Text(String(localized: "DualPane needs Full Disk Access to show this folder.", bundle: .module))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if let url = Self.fullDiskAccessURL {
                    Button(String(localized: "Open Full Disk Access Settings…", bundle: .module)) {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            Button(String(localized: "Try Again", bundle: .module), action: retry)
        }
        .padding(24)
        .frame(maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}
