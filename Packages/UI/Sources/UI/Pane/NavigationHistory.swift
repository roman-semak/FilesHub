import Core

/// Back/forward history of one pane, like a browser.
public struct NavigationHistory: Equatable, Sendable {
    /// Paths visited before the current one, oldest first.
    public private(set) var backStack: [VFSPath] = []
    /// Paths to return to with "forward", nearest last.
    public private(set) var forwardStack: [VFSPath] = []

    /// Entries kept in each direction.
    static let limit = 100

    /// Creates an empty history.
    public init() {}

    /// `true` if ``goBack(from:)`` would return a path.
    public var canGoBack: Bool {
        !backStack.isEmpty
    }

    /// `true` if ``goForward(from:)`` would return a path.
    public var canGoForward: Bool {
        !forwardStack.isEmpty
    }

    /// Records leaving `current` for a new location. This clears the forward history.
    public mutating func visit(leaving current: VFSPath) {
        backStack.append(current)
        if backStack.count > Self.limit {
            backStack.removeFirst()
        }
        forwardStack.removeAll()
    }

    /// Steps back. Returns the path to show, or `nil` if there is none.
    public mutating func goBack(from current: VFSPath) -> VFSPath? {
        guard let target = backStack.popLast() else { return nil }
        forwardStack.append(current)
        return target
    }

    /// Steps forward. Returns the path to show, or `nil` if there is none.
    public mutating func goForward(from current: VFSPath) -> VFSPath? {
        guard let target = forwardStack.popLast() else { return nil }
        backStack.append(current)
        return target
    }
}
