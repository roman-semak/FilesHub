extension PaneViewModel {
    /// Takes the view mode, size and saver of `other`, so a new tab or a replaced pane looks like the one before.
    func adoptView(of other: PaneViewModel) {
        // Settings first: copying them is not a change the app needs to save again.
        viewSettings = other.viewSettings
        onViewSettingsChange = other.onViewSettingsChange
    }

    /// Whether `command` (a view command) can do anything now.
    func canPerformView(_ command: PaneCommand) -> Bool {
        switch command {
        case .zoomIn: viewSettings.canZoomIn
        case .zoomOut: viewSettings.canZoomOut
        default: true
        }
    }

    /// Runs one of the view commands.
    func performView(_ command: PaneCommand) {
        switch command {
        case .viewAsList: viewSettings.mode = .list
        case .viewAsIcons: viewSettings.mode = .icons
        case .viewAsGrid: viewSettings.mode = .grid
        case .zoomIn: viewSettings.step(1)
        case .zoomOut: viewSettings.step(-1)
        case .zoomReset: viewSettings.resetZoom()
        default: break
        }
    }
}
