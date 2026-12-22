import AppKit
import Quartz

/// `NSCollectionView` with the pane's keyboard handling, focus reporting and right-click menu: the tile
/// views' counterpart of ``PaneNSTableView``.
final class PaneNSCollectionView: NSCollectionView {
    /// Receives bound keys.
    var onCommand: ((KeymapCommand) -> Void)?
    /// The command a key press runs, from the active keymap (set by the coordinator).
    var commandForKey: ((UInt16, NSEvent.ModifierFlags) -> KeymapCommand?)?
    /// Called when the view becomes first responder (clicked, or focused by Tab).
    var onFocus: (() -> Void)?
    /// The lines of the right-click menu; the flag says whether the click was on an item.
    var contextMenuEntries: ((_ onItem: Bool) -> [ContextMenuEntry])?
    /// The user changed the selection with the mouse (the keyboard goes through the delegate).
    var onSelectionChange: (() -> Void)?
    /// An item was double-clicked.
    var onOpenItem: ((Int) -> Void)?
    /// Whether this pane should own keyboard focus. Applied once the view is in a window.
    var wantsFocus = false
    /// Feeds the Quick Look panel while this view controls it.
    weak var previewController: (any QLPreviewPanelDataSource & QLPreviewPanelDelegate)?

    private static let arrowKeyCodes: Set<UInt16> = [123, 124, 125, 126]

    override var acceptsFirstResponder: Bool {
        true
    }

    override func keyDown(with event: NSEvent) {
        // Arrows move the selection through the grid. In the list Left / Right fold folders, here they
        // must not: the keymap is skipped for them (Shift extends the selection, which AppKit does).
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if Self.arrowKeyCodes.contains(event.keyCode), modifiers.isSubset(of: .shift) {
            super.keyDown(with: event)
        } else if let command = commandForKey?(event.keyCode, event.modifierFlags) {
            onCommand?(command)
        } else {
            super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        onSelectionChange?()
        if event.clickCount == 2,
           let item = indexPathForItem(at: convert(event.locationInWindow, from: nil))?.item
        {
            onOpenItem?(item)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenu(atItem: indexPathForItem(at: convert(event.locationInWindow, from: nil))?.item ?? -1)
    }

    /// The menu for a right-click on `item` (`-1` for the empty part): the same rules as the table's
    /// (``PaneNSTableView/contextMenu(atRow:)``).
    func contextMenu(atItem item: Int) -> NSMenu? {
        guard let contextMenuEntries else { return nil }
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        onFocus?()
        if item >= 0 {
            let path = IndexPath(item: item, section: 0)
            if !selectionIndexPaths.contains(path) {
                selectionIndexPaths = [path]
                onSelectionChange?()
            }
        } else if !selectionIndexPaths.isEmpty {
            // Like Finder: a click on empty space selects nothing, so New Folder there means the shown folder.
            selectionIndexPaths = []
            onSelectionChange?()
        }
        let entries = contextMenuEntries(item >= 0)
        guard !entries.isEmpty else { return nil }
        return ContextMenuBuilder.menu(from: entries, target: self, action: #selector(runContextCommand(_:)))
    }

    @objc func runContextCommand(_ sender: NSMenuItem) {
        if let command = sender.representedObject as? KeymapCommand {
            onCommand?(command)
        }
    }

    /// Edit ▸ Copy / Paste send `copy:` / `paste:` to the first responder.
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

    /// Takes keyboard focus if this is the active pane and it doesn't have focus yet.
    func focusIfNeeded() {
        guard wantsFocus, let window, window.firstResponder !== self else { return }
        window.makeFirstResponder(self)
    }

    // MARK: Quick Look (see PaneTableView+QuickLook.swift for the table's version)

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
}
