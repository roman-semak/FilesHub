import AppKit
import Core

/// A reusable table cell with an optional icon and one line of text, for the compare tables.
enum TextCell {
    /// A recycled cell for `identifier`, or a new one. Tables keep a pool of cells per identifier
    /// and only create as many as are visible.
    @MainActor
    static func make(in tableView: NSTableView, identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        if let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView {
            cell.imageView?.image = nil
            return cell
        }
        let cell = NSTableCellView()
        cell.identifier = identifier
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingMiddle
        text.translatesAutoresizingMaskIntoConstraints = false
        let image = NSImageView()
        image.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(image)
        cell.addSubview(text)
        cell.textField = text
        cell.imageView = image
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 16),
            image.heightAnchor.constraint(equalToConstant: 16),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 4),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    static func size(_ item: FileItem?) -> String {
        guard let item else { return "" }
        guard item.kind != .directory else { return "—" }
        return item.size?.formatted(.byteCount(style: .file)) ?? "—"
    }

    static func date(_ item: FileItem?) -> String {
        guard let item else { return "" }
        return item.modified?.formatted(date: .numeric, time: .shortened) ?? "—"
    }
}
