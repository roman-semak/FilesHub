extension PaneTableView.Coordinator {
    /// Hands the table the closures it calls back: bound keys, focus and the right-click menu. They read
    /// `actions` when called, because SwiftUI replaces it on every update.
    func connectCallbacks(of tableView: PaneNSTableView) {
        tableView.onCommand = { [weak self] in self?.actions.onCommand($0) }
        tableView.commandForKey = { [weak self] in self?.actions.keymap.command(keyCode: $0, modifiers: $1) }
        tableView.onFocus = { [weak self] in self?.actions.onFocus() }
        tableView.contextMenuEntries = { [weak self] in self?.actions.contextMenu($0) ?? [] }
    }
}
