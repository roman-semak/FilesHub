import AppKit

/// Name column cell: indentation for tree depth, a disclosure triangle for folders, icon, name.
///
/// The table stays a flat `NSTableView` (expanded children are just extra rows), so indentation is
/// drawn by the cell itself instead of by `NSOutlineView`.
final class PaneNameCell: NSTableCellView {
    static let indentPerLevel: CGFloat = 16

    let disclosure = NSButton()
    var onToggle: (() -> Void)?
    private var indent: NSLayoutConstraint?

    override init(frame: NSRect) {
        super.init(frame: frame)
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.title = ""
        disclosure.controlSize = .small
        disclosure.target = self
        disclosure.action = #selector(toggled)
        // Keyboard users expand with →; the triangle is for the mouse and shouldn't steal focus.
        disclosure.refusesFirstResponder = true
        disclosure.translatesAutoresizingMaskIntoConstraints = false

        let image = NSImageView()
        image.translatesAutoresizingMaskIntoConstraints = false
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingMiddle
        text.translatesAutoresizingMaskIntoConstraints = false
        for view in [disclosure, image, text] as [NSView] {
            addSubview(view)
        }
        imageView = image
        textField = text

        let indent = disclosure.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2)
        self.indent = indent
        NSLayoutConstraint.activate([
            indent,
            disclosure.centerYAnchor.constraint(equalTo: centerYAnchor),
            disclosure.widthAnchor.constraint(equalToConstant: 13),
            image.leadingAnchor.constraint(equalTo: disclosure.trailingAnchor, constant: 3),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 16),
            image.heightAnchor.constraint(equalToConstant: 16),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    /// Updates the parts that depend on the row.
    func configure(depth: Int, isFolder: Bool, isExpanded: Bool) {
        indent?.constant = 2 + CGFloat(max(depth, 0)) * Self.indentPerLevel
        disclosure.isHidden = !isFolder
        disclosure.state = isExpanded ? .on : .off
        disclosure.setAccessibilityLabel(
            isExpanded ? String(localized: "Collapse", bundle: .module) : String(localized: "Expand", bundle: .module)
        )
    }

    @objc private func toggled() {
        onToggle?()
    }
}
