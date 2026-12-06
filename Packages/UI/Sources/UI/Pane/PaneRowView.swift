import AppKit

/// A pane row that draws the theme's selection and cursor-row colors.
///
/// `NSTableView` asks its delegate for a row view per row (`tableView(_:rowViewForRow:)`); overriding
/// `drawSelection(in:)` here is the AppKit way to change only how selected rows are painted. With
/// system selection colors it defers to `super`, so the default look is unchanged.
final class PaneRowView: NSTableRowView {
    /// Identifier for recycling row views.
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("PaneRow")

    /// The theme to draw with; updated on reuse and when the theme changes.
    var theme = PaneTheme.standard {
        didSet {
            guard theme != oldValue else { return }
            needsDisplay = true
        }
    }

    /// Whether this row is the cursor row (the table's `selectedRow`).
    var isCursor = false {
        didSet {
            guard isCursor != oldValue else { return }
            needsDisplay = true
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard !theme.usesSystemSelection else {
            super.drawSelection(in: dirtyRect)
            return
        }
        var color = theme.color(isCursor ? .cursorRow : .selection)
        // An inactive pane (or window) shows its selection muted, as AppKit does with gray.
        if !isEmphasized {
            color = color.withAlphaComponent(color.alphaComponent * 0.45)
        }
        color.setFill()
        bounds.fill(using: .sourceOver)
    }
}
