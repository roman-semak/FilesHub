import Core

/// The panel shown over the window: the ⌘K command palette or Quick Open (⌘P).
public enum PaletteOverlay: Identifiable {
    /// The command palette.
    case commands(CommandPaletteModel)
    /// Quick Open.
    case quickOpen(QuickOpenModel)

    public var id: ObjectIdentifier {
        switch self {
        case let .commands(model): ObjectIdentifier(model)
        case let .quickOpen(model): ObjectIdentifier(model)
        }
    }
}

/// What Return does with a Quick Open result.
public enum QuickOpenAction: Sendable {
    /// Folder: go into it. File: select it in its folder.
    case reveal
    /// Like ``reveal``, then open the file in its app (⌘Return).
    case open
}

public extension DualPaneViewModel {
    /// Whether the palette or Quick Open can be shown (no other dialog is up).
    var canShowPalette: Bool {
        isShowingPanes
    }

    /// Shows the ⌘K command palette for the active pane.
    func showCommandPalette() {
        guard canShowPalette else { return }
        let commands = CommandRegistry.descriptors(for: self)
        palette = .commands(CommandPaletteModel(commands: commands, recents: commandRecents))
    }

    /// Shows Quick Open (⌘P) for the active pane's folder and starts listing below it.
    func showQuickOpen() {
        guard canShowPalette else { return }
        let pane = activePane
        let isLocal = fileURLProvider.map { $0.id == pane.provider.id } ?? false
        let model = QuickOpenModel(
            provider: pane.provider,
            root: pane.path,
            limits: isLocal ? .local : .remote,
            includesHidden: pane.showsHidden
        )
        palette = .quickOpen(model)
        model.start()
    }

    /// Runs the palette's highlighted command once the panel is gone (a dialog the command opens
    /// can't be presented while the palette's sheet is still closing).
    func runSelectedCommand(_ model: CommandPaletteModel) {
        guard let command = model.takeSelectedCommand() else { return }
        closePalette(then: command.action)
    }

    /// Shows a Quick Open result in the active pane, and with ``QuickOpenAction/open`` opens it.
    func openQuickOpenResult(_ result: QuickOpenResult, _ action: QuickOpenAction) {
        guard case let .quickOpen(model) = palette else { return }
        let side = activeSide
        closePalette { [weak self] in
            guard let self, pane(side).provider.id == model.provider.id else { return }
            let pane = pane(side)
            let item = result.entry.item
            if item.kind == .directory {
                pane.navigate(to: item.path)
            } else {
                pane.reveal(item)
                if action == .open {
                    pane.open(item)
                }
            }
        }
    }

    /// Hides the palette (Esc), then runs `action`.
    func closePalette(then action: (@MainActor () -> Void)? = nil) {
        if case let .quickOpen(model) = palette {
            model.cancel()
        }
        afterPaletteDismissal = action
        palette = nil
    }

    /// Called when the palette's sheet has gone away: runs what was chosen in it.
    func paletteDidDismiss() {
        let action = afterPaletteDismissal
        afterPaletteDismissal = nil
        action?()
    }
}
