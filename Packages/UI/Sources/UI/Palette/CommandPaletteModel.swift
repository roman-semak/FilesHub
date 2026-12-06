import Observation

/// The ⌘K palette's state: the commands, the typed query, the ranked rows and the selected row.
@MainActor
@Observable
public final class CommandPaletteModel: Identifiable {
    /// A command as listed, with the title characters that matched the query.
    public struct Row: Identifiable {
        /// The command.
        public let command: CommandDescriptor
        /// Matched characters of the title, for highlighting.
        public let highlights: [Range<Int>]

        public var id: String {
            command.id
        }
    }

    /// The text typed in the search field. Changing it re-ranks the rows.
    public var query = "" {
        didSet { refilter() }
    }

    /// Commands matching ``query``: enabled before disabled, best match (and recently used) first.
    public private(set) var rows: [Row] = []
    /// Index of the highlighted row in ``rows``.
    public private(set) var selection: Int?

    @ObservationIgnored private let commands: [CommandDescriptor]
    @ObservationIgnored private let recents: CommandRecents

    /// Creates a palette over `commands`. Recently used ones come first.
    public init(commands: [CommandDescriptor], recents: CommandRecents) {
        self.commands = commands
        self.recents = recents
        refilter()
    }

    /// The highlighted row.
    public var selectedRow: Row? {
        selection.flatMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    /// Moves the highlight up (negative) or down, stopping at the ends.
    public func moveSelection(by delta: Int) {
        guard !rows.isEmpty else { return }
        let current = selection ?? -1
        selection = min(max(current + delta, 0), rows.count - 1)
    }

    /// Highlights the row at `index`.
    public func select(_ index: Int) {
        if rows.indices.contains(index) {
            selection = index
        }
    }

    /// The highlighted command if it can run, recorded as recently used. `nil` for a disabled
    /// command (nothing happens).
    public func takeSelectedCommand() -> CommandDescriptor? {
        guard let command = selectedRow?.command, command.isEnabled else { return nil }
        recents.record(command.id)
        return command
    }

    private func refilter() {
        let matcher = FuzzyMatcher(query)
        let recentIDs = recents.ids
        var ranked: [Ranked] = []
        for (order, command) in commands.enumerated() {
            guard let match = matcher.match(command.title) else { continue }
            let recency = recentIDs.firstIndex(of: command.id).map { recents.limit - $0 } ?? 0
            // Without a query recency alone orders the list; with one it breaks near-ties.
            let score = matcher.isEmpty ? recency : match.score + recency * 2
            ranked.append(Ranked(row: Row(command: command, highlights: match.ranges), score: score, order: order))
        }
        ranked.sort { lhs, rhs in
            if lhs.row.command.isEnabled != rhs.row.command.isEnabled {
                return lhs.row.command.isEnabled
            }
            return lhs.score != rhs.score ? lhs.score > rhs.score : lhs.order < rhs.order
        }
        rows = ranked.map(\.row)
        selection = rows.isEmpty ? nil : 0
    }

    /// A row with its sort keys.
    private struct Ranked {
        let row: Row
        let score: Int
        let order: Int
    }
}
