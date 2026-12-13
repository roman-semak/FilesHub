import AppKit
import VFS

/// Name column cell: indentation for tree depth, a disclosure triangle for folders, icon, name, and
/// a badge when the provider attached a note to the item (``ItemAnnotation``).
///
/// The table stays a flat `NSTableView` (expanded children are just extra rows), so indentation is
/// drawn by the cell itself instead of by `NSOutlineView`.
final class PaneNameCell: PaneTextCell {
    static let indentPerLevel: CGFloat = 16

    /// Where the name starts inside the cell (indent, triangle, icon and gaps, as laid out below).
    static func textLeading(depth: Int) -> CGFloat {
        2 + CGFloat(max(depth, 0)) * indentPerLevel + 13 + 3 + 16 + 6
    }

    let disclosure = NSButton()
    /// Warning/info symbol after the name; hidden unless the row has an annotation.
    let badge = NSImageView()
    var onToggle: (() -> Void)?
    private var indent: NSLayoutConstraint?
    /// The name ends at the cell's edge, or before the badge when one is shown. Toggling two
    /// constraints is enough; cells are recycled while scrolling, so this runs often.
    private var textToEdge: NSLayoutConstraint?
    private var textToBadge: NSLayoutConstraint?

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
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.isHidden = true
        for view in [disclosure, image, text, badge] as [NSView] {
            addSubview(view)
        }
        imageView = image
        textField = text

        let indent = disclosure.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2)
        self.indent = indent
        let textToEdge = text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
        self.textToEdge = textToEdge
        textToBadge = text.trailingAnchor.constraint(equalTo: badge.leadingAnchor, constant: -4)
        NSLayoutConstraint.activate([
            indent,
            disclosure.centerYAnchor.constraint(equalTo: centerYAnchor),
            disclosure.widthAnchor.constraint(equalToConstant: 13),
            image.leadingAnchor.constraint(equalTo: disclosure.trailingAnchor, constant: 3),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 16),
            image.heightAnchor.constraint(equalToConstant: 16),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
            textToEdge,
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 14),
            badge.heightAnchor.constraint(equalToConstant: 14),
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

    /// Shows `annotation` as a badge with a tooltip and a VoiceOver label, or hides the badge.
    func setAnnotation(_ annotation: ItemAnnotation?) {
        guard let annotation else {
            // The common case on every scroll: nothing to undo for a cell that had no badge.
            guard !badge.isHidden else { return }
            badge.isHidden = true
            badge.toolTip = nil
            badge.setAccessibilityLabel(nil)
            textToBadge?.isActive = false
            textToEdge?.isActive = true
            return
        }
        let isWarning = annotation.severity == .warning
        let kind = isWarning ? String(localized: "Warning", bundle: .module) : String(
            localized: "Note",
            bundle: .module
        )
        badge.image = NSImage(
            systemSymbolName: isWarning ? "exclamationmark.triangle" : "info.circle", accessibilityDescription: kind
        )
        badge.contentTintColor = isWarning ? .systemOrange : .secondaryLabelColor
        badge.toolTip = annotation.message
        badge.setAccessibilityElement(true)
        badge.setAccessibilityRole(.image)
        badge.setAccessibilityLabel(String(localized: "\(kind): \(annotation.message)", bundle: .module))
        badge.isHidden = false
        textToEdge?.isActive = false
        textToBadge?.isActive = true
    }

    @objc private func toggled() {
        onToggle?()
    }
}
