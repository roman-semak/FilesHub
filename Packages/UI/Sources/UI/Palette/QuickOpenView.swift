import SwiftUI

/// Quick Open (⌘P): a fuzzy file finder below the active pane's folder.
struct QuickOpenView: View {
    @Bindable var model: QuickOpenModel
    let onChoose: (QuickOpenResult, QuickOpenAction) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                PaletteSearchField(
                    text: $model.query,
                    placeholder: String(localized: "Go to file", bundle: .module),
                    onMove: move,
                    onSubmit: { withCommand in choose(withCommand ? .open : .reveal) },
                    onCancel: onClose
                )
            }
            .padding(12)
            Divider()
            PaletteList(rows: model.results, selection: model.selection, onClick: click) { result, isSelected in
                row(result, isSelected: isSelected)
            }
            .frame(maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: 620, height: 420)
    }

    private func row(_ result: QuickOpenResult, isSelected: Bool) -> some View {
        let parts = Self.parts(of: result)
        return PaletteRow(
            symbol: result.entry.item.kind == .directory ? "folder" : "doc",
            title: result.entry.item.name,
            titleHighlights: parts.name,
            subtitle: parts.folder,
            subtitleHighlights: parts.folderHighlights,
            trailing: nil,
            isEnabled: true,
            isSelected: isSelected,
            accessibilityText: result.entry.relativePath
        )
    }

    private var footer: some View {
        HStack {
            Text(status)
            Spacer()
            Text(String(localized: "↩ Show in Pane   ⌘↩ Open", bundle: .module))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var status: String {
        let count = model.entryCount.formatted()
        switch model.phase {
        case .loading: return String(localized: "Listing… \(count) items", bundle: .module)
        case .finished: return String(localized: "\(count) items", bundle: .module)
        case .truncated: return String(localized: "Stopped at \(count) items", bundle: .module)
        case let .failed(message): return message
        }
    }

    private func move(_ delta: Int) {
        model.moveSelection(by: delta)
        if let result = model.selectedResult {
            PaletteRow.announce(result.entry.relativePath)
        }
    }

    private func click(_ index: Int) {
        model.select(index)
        choose(.reveal)
    }

    private func choose(_ action: QuickOpenAction) {
        if let result = model.selectedResult {
            onChoose(result, action)
        }
    }

    /// The match split into the name (title) and the enclosing folder path (subtitle).
    static func parts(of result: QuickOpenResult) -> Parts {
        let offset = result.entry.nameOffset
        let name = FuzzyMatch(score: 0, positions: result.match.positions.filter { $0 >= offset }.map { $0 - offset })
        let inFolder = FuzzyMatch(score: 0, positions: result.match.positions.filter { $0 < offset - 1 })
        return Parts(
            name: name.ranges,
            folder: String(result.entry.relativePath.prefix(max(0, offset - 1))),
            folderHighlights: inFolder.ranges
        )
    }

    /// A result's name and folder, each with its highlighted characters.
    struct Parts {
        let name: [Range<Int>]
        let folder: String
        let folderHighlights: [Range<Int>]
    }
}
