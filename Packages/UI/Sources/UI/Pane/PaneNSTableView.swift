import AppKit
import Quartz

/// `NSTableView` with pane-specific keyboard handling and focus reporting.
///
/// Subclassing is the AppKit way to intercept keys: `keyDown` gets every key press while the table
/// is first responder. Keys without a binding fall through to `super`, which keeps arrow keys,
/// Page Up/Down and type-to-select working.
final class PaneNSTableView: NSTableView {
    /// Receives bound keys.
    var onCommand: ((KeymapCommand) -> Void)?
    /// The command a key press runs, from the active keymap (set by the coordinator).
    var commandForKey: ((UInt16, NSEvent.ModifierFlags) -> KeymapCommand?)?
    /// Called when the table becomes first responder (clicked, or focused by Tab).
    var onFocus: (() -> Void)?
    /// The lines of the right-click menu; the flag says whether the click was on a row.
    var contextMenuEntries: ((_ onItem: Bool) -> [ContextMenuEntry])?
    /// Whether this pane should own keyboard focus. Applied once the table is in a window.
    var wantsFocus = false
    /// A name is being edited over a row: the field keeps the keyboard.
    var isRenaming = false
    /// Feeds the Quick Look panel while this table controls it.
    weak var previewController: (any QLPreviewPanelDataSource & QLPreviewPanelDelegate)?
    /// A theme's stripe color. `nil` uses AppKit's own alternating rows
    /// (`usesAlternatingRowBackgroundColors`), which can't take custom colors.
    var stripeColor: NSColor? {
        didSet { needsDisplay = true }
    }

    /// Paints the theme's stripes behind the rows (and below the last one, like AppKit does).
    /// Rows have transparent backgrounds, so overriding this one method colors the whole table.
    override func drawBackground(inClipRect clipRect: NSRect) {
        super.drawBackground(inClipRect: clipRect)
        let height = rowHeight + intercellSpacing.height
        guard let stripeColor, height > 0 else { return }
        stripeColor.setFill()
        var row = Int(max(clipRect.minY, 0) / height)
        while CGFloat(row) * height < clipRect.maxY {
            if row % 2 == 1 {
                NSRect(x: clipRect.minX, y: CGFloat(row) * height, width: clipRect.width, height: height)
                    .fill(using: .sourceOver)
            }
            row += 1
        }
    }

    override func keyDown(with event: NSEvent) {
        // Menu items with a shortcut get the key first (AppKit's key-equivalent pass), so only keys
        // the menus don't hold reach this point: no key runs two commands.
        if let command = commandForKey?(event.keyCode, event.modifierFlags) {
            onCommand?(command)
        } else {
            super.keyDown(with: event)
        }
    }

    /// AppKit asks for the menu on every right-click (or ctrl-click). The row under the pointer decides
    /// which menu: a file's or the empty part's (see `PaneContextMenu.swift`).
    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenu(atRow: row(at: convert(event.locationInWindow, from: nil)))
    }

    /// Edit ▸ Copy / Paste send `copy:` / `paste:` to the first responder. Answering them here makes
    /// the standard menu items (and ⌘C / ⌘V) work on files while the table has focus.
    @objc func copy(_: Any?) {
        onCommand?(.pane(.copyItems))
    }

    @objc func paste(_: Any?) {
        onCommand?(.pane(.paste))
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocus?()
        }
        return accepted
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusIfNeeded()
    }

    /// Keeps the Name column sized so all columns fit the visible width (like Finder). AppKit's
    /// column autoresizing doesn't reliably kick in for a table created in code inside SwiftUI,
    /// so we listen for the clip view's frame changes and adjust the first column ourselves.
    func trackWidth(of clipView: NSClipView) {
        clipView.postsFrameChangedNotifications = true
        widthObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self] _ in
            // `queue: .main` guarantees the main thread, but the compiler can't see that through the closure.
            MainActor.assumeIsolated { self?.fitNameColumn() }
        }
    }

    /// Resizes the Name column so the last column ends at the clip view's right edge.
    func fitNameColumn() {
        guard let clipWidth = enclosingScrollView?.contentView.bounds.width, clipWidth > 0,
              let nameColumn = tableColumns.first, numberOfColumns > 0
        else { return }
        let overflow = rect(ofColumn: numberOfColumns - 1).maxX - clipWidth
        guard abs(overflow) >= 0.5 else { return }
        nameColumn.width = max(nameColumn.minWidth, nameColumn.width - overflow)
    }

    // MARK: Quick Look

    /// The Quick Look panel walks the responder chain asking "who wants to control me?".
    /// Answering yes here makes the focused table the panel's controller. These methods come from
    /// an Objective-C category, so Swift sees them as nonisolated; AppKit calls them on the main thread.
    override func acceptsPreviewPanelControl(_: QLPreviewPanel?) -> Bool {
        MainActor.assumeIsolated { previewController != nil }
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel?) {
        MainActor.assumeIsolated {
            panel?.dataSource = previewController
            panel?.delegate = previewController
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel?) {
        MainActor.assumeIsolated {
            panel?.dataSource = nil
            panel?.delegate = nil
        }
    }

    private var widthObserver: (any NSObjectProtocol)?

    /// Takes keyboard focus if this is the active pane and it doesn't have focus yet.
    func focusIfNeeded() {
        guard wantsFocus, !isRenaming, let window, window.firstResponder !== self else { return }
        window.makeFirstResponder(self)
    }
}
