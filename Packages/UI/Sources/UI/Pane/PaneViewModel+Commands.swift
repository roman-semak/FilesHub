extension PaneViewModel {
    /// Runs a keyboard/menu command. Window commands (switching panes, tabs) are handled by
    /// ``DualPaneViewModel`` and ignored here.
    public func perform(_ command: PaneCommand) {
        switch command {
        case .open, .goUp, .back, .forward, .expand, .collapse:
            performNavigation(command)
        case .exitArchive: exitArchive()
        case .viewAsList, .viewAsIcons, .viewAsGrid, .zoomIn, .zoomOut, .zoomReset: performView(command)
        case .toggleHidden: showsHidden.toggle()
        case .reload: reload()
        case .quickLook: quickLookRequest += 1
        case .calculateSizes: calculateFolderSizes()
        case .switchPane, .newTab, .closeTab, .nextTab, .previousTab, .copyToOtherPane, .moveToOtherPane, .edit,
             .rename, .batchRename,
             .newFolder, .newFile, .trash, .deletePermanently, .copyItems, .paste, .moveHere,
             .search, .uninstallApp, .openInTerminal, .view, .editBuiltIn,
             .openArchive, .createArchive, .pinFolder, .pinCurrentFolder:
            break // handled by the window
        }
    }

    private func performNavigation(_ command: PaneCommand) {
        switch command {
        case .open:
            if let item = cursorItem {
                open(item)
            }
        case .goUp: goUp()
        case .back: goBack()
        case .forward: goForward()
        case .expand: expandCursor()
        case .collapse: collapseCursor()
        default: break
        }
    }
}
