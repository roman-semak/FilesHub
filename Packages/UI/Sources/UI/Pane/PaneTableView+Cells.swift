import AppKit
import Core
import VFS

/// What cells show: column texts, and annotation badges (only the Name cells of rows whose note
/// changed are reloaded).
extension PaneTableView.Coordinator {
    static func text(for item: FileItem, column: PaneColumn) -> String {
        switch column {
        case .name: item.name
        case .git: ""
        case .size: item.size?.formatted(.byteCount(style: .file)) ?? "—"
        case .modified: item.modified?.formatted(date: .numeric, time: .shortened) ?? "—"
        }
    }

    /// Takes the new notes and reloads the Name cell of every shown row whose note changed.
    /// With no notes before or after (every provider but a few) it returns at once.
    func applyAnnotations(_ new: [VFSPath: ItemAnnotation], to tableView: NSTableView) {
        guard new != annotations else { return }
        var changed = Set<VFSPath>()
        for (path, note) in new where annotations[path] != note {
            changed.insert(path)
        }
        for path in annotations.keys where new[path] == nil {
            changed.insert(path)
        }
        annotations = new
        let affected = IndexSet(rows.indices.filter { changed.contains(rows[$0].path) })
        guard !affected.isEmpty else { return }
        tableView.reloadData(forRowIndexes: affected, columnIndexes: [0])
    }

    /// Creates a reusable cell. `makeView(withIdentifier:)` returns recycled cells after the first screenful.
    static func makeCell(for column: PaneColumn) -> NSTableCellView {
        if column == .name {
            let cell = PaneNameCell()
            cell.identifier = column.identifier
            return cell
        }
        let cell = NSTableCellView()
        cell.identifier = column.identifier
        let textField = NSTextField(labelWithString: "")
        textField.lineBreakMode = .byTruncatingMiddle
        textField.alignment = column.alignment
        textField.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textField.textColor = .secondaryLabelColor
        textField.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(textField)
        cell.textField = textField
        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
