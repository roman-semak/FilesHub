import Observation

/// The two panes of a window and which one has keyboard focus.
@MainActor
@Observable
public final class DualPaneViewModel {
    /// A pane position.
    public enum Side: Sendable {
        case left
        case right

        /// The opposite side.
        public var other: Side {
            self == .left ? .right : .left
        }
    }

    /// Tabs of the left side.
    public let leftTabs: PaneTabs
    /// Tabs of the right side.
    public let rightTabs: PaneTabs
    /// The pane that receives keyboard commands.
    public private(set) var activeSide: Side = .left

    /// Creates a window model with one tab per side.
    public init(left: PaneViewModel, right: PaneViewModel) {
        leftTabs = PaneTabs(left)
        rightTabs = PaneTabs(right)
    }

    /// The visible left pane.
    public var left: PaneViewModel {
        leftTabs.selected
    }

    /// The visible right pane.
    public var right: PaneViewModel {
        rightTabs.selected
    }

    /// The tabs at `side`.
    public func tabs(_ side: Side) -> PaneTabs {
        side == .left ? leftTabs : rightTabs
    }

    /// The visible pane at `side`.
    public func pane(_ side: Side) -> PaneViewModel {
        tabs(side).selected
    }

    /// The pane with keyboard focus.
    public var activePane: PaneViewModel {
        pane(activeSide)
    }

    /// Makes `side` active. Setting the same value is a no-op, so focus callbacks during view
    /// updates don't trigger another SwiftUI update.
    public func activate(_ side: Side) {
        if activeSide != side {
            activeSide = side
        }
    }

    /// Runs a command from the pane at `side`.
    public func perform(_ command: PaneCommand, from side: Side) {
        switch command {
        case .switchPane: activate(side.other)
        case .newTab: tabs(side).newTab()
        case .closeTab: tabs(side).closeSelected()
        case .nextTab: tabs(side).selectRelative(1)
        case .previousTab: tabs(side).selectRelative(-1)
        default: pane(side).perform(command)
        }
    }

    /// Loads both panes.
    public func start() {
        leftTabs.start()
        rightTabs.start()
    }
}
