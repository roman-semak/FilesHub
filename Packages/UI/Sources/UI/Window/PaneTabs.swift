import Core
import Observation

/// The tabs of one side of the window. Each tab is a full ``PaneViewModel`` with its own folder,
/// history and selection, so switching tabs is instant.
@MainActor
@Observable
public final class PaneTabs {
    /// Open tabs, left to right. Never empty.
    public private(set) var tabs: [PaneViewModel]
    /// Index of the visible tab.
    public private(set) var selectedIndex = 0

    /// Creates the tab list with one tab.
    public init(_ first: PaneViewModel) {
        tabs = [first]
    }

    /// The visible tab.
    public var selected: PaneViewModel {
        tabs[selectedIndex]
    }

    /// Opens a tab on the current folder right after the current tab, and shows it.
    public func newTab() {
        let tab = selected.makeSibling()
        tabs.insert(tab, at: selectedIndex + 1)
        selectedIndex += 1
        tab.start()
    }

    /// Closes the tab at `index`. The last tab can't be closed.
    public func close(at index: Int) {
        guard tabs.count > 1, tabs.indices.contains(index) else { return }
        tabs[index].stop()
        tabs.remove(at: index)
        if selectedIndex > index || selectedIndex == tabs.count {
            selectedIndex -= 1
        }
    }

    /// Closes the visible tab.
    public func closeSelected() {
        close(at: selectedIndex)
    }

    /// Shows the tab at `index`.
    public func select(_ index: Int) {
        guard tabs.indices.contains(index), index != selectedIndex else { return }
        selectedIndex = index
    }

    /// Shows the tab `offset` places away, wrapping around.
    public func selectRelative(_ offset: Int) {
        let count = tabs.count
        select(((selectedIndex + offset) % count + count) % count)
    }

    /// Puts `pane` in place of the visible tab (e.g. after connecting to a server) and loads it.
    public func replaceSelected(with pane: PaneViewModel) {
        tabs[selectedIndex].stop()
        tabs[selectedIndex] = pane
        pane.start()
    }

    /// Puts `pane` in place of the tab showing `old` (wherever it is now) and loads it.
    /// Returns `false` if `old` is no longer one of these tabs.
    @discardableResult
    public func replace(_ old: PaneViewModel, with pane: PaneViewModel, selecting child: VFSPath? = nil) -> Bool {
        // `===`: the same tab object, not one that happens to show the same folder.
        guard let index = tabs.firstIndex(where: { $0 === old }) else { return false }
        old.stop()
        tabs[index] = pane
        pane.start(selecting: child)
        return true
    }

    /// Whether `pane` is one of these tabs.
    public func contains(_ pane: PaneViewModel) -> Bool {
        tabs.contains { $0 === pane }
    }

    /// Loads the visible tab. Other tabs load when they're created.
    public func start() {
        selected.start()
    }
}
