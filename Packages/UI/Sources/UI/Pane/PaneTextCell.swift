import AppKit

/// A pane cell whose text uses theme colors: one color normally, the "marked items" color while
/// its row is selected and emphasized.
///
/// AppKit tells a cell its row is selected by setting `backgroundStyle` (`.emphasized` on the
/// accent-colored selection). Overriding the property is how a cell reacts to that.
class PaneTextCell: NSTableCellView {
    /// Text color on an unselected row.
    var normalColor: NSColor = .labelColor {
        didSet { applyTextColor() }
    }

    /// Text color on a selected row of the focused pane.
    var markedColor: NSColor = .alternateSelectedControlTextColor {
        didSet { applyTextColor() }
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyTextColor() }
    }

    private func applyTextColor() {
        textField?.textColor = backgroundStyle == .emphasized ? markedColor : normalColor
    }
}
