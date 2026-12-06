import Operations

/// Counts of compared entries by status. Folders on both sides count only through their contents.
public struct CompareSummary: Sendable, Equatable {
    /// Equal entries.
    public var same = 0
    /// Entries only on the left (a folder counts once).
    public var leftOnly = 0
    /// Entries only on the right.
    public var rightOnly = 0
    /// Newer on the left.
    public var leftNewer = 0
    /// Newer on the right.
    public var rightNewer = 0
    /// Different with no newer side.
    public var differs = 0
    /// File on one side, folder on the other.
    public var typeMismatch = 0
    /// Entries that couldn't be compared.
    public var errors = 0

    /// Creates an empty summary.
    public init() {}

    /// Counts every entry under `entries`.
    public init(_ entries: [CompareEntry]) {
        for entry in entries {
            add(entry)
        }
    }

    /// Entries that are not `same`.
    public var differences: Int {
        leftOnly + rightOnly + leftNewer + rightNewer + differs + typeMismatch + errors
    }

    private mutating func add(_ entry: CompareEntry) {
        if entry.isSharedDirectory, entry.status != .typeMismatch, !isError(entry.status) {
            entry.children.forEach { add($0) }
            return
        }
        switch entry.status {
        case .same: same += 1
        case .leftOnly: leftOnly += 1
        case .rightOnly: rightOnly += 1
        case .leftNewer: leftNewer += 1
        case .rightNewer: rightNewer += 1
        case .differs: differs += 1
        case .typeMismatch: typeMismatch += 1
        case .error: errors += 1
        }
    }

    private func isError(_ status: CompareStatus) -> Bool {
        if case .error = status {
            return true
        }
        return false
    }
}

/// The outcome of ``FolderComparer/compare(_:_:progress:)``.
public struct CompareResult: Sendable {
    /// The compared left folder.
    public let left: Location
    /// The compared right folder.
    public let right: Location
    /// The options it ran with.
    public let options: CompareOptions
    /// Top-level entries of the tree, sorted by name.
    public let entries: [CompareEntry]
    /// Counts by status.
    public let summary: CompareSummary

    /// Creates a result.
    public init(left: Location, right: Location, options: CompareOptions, entries: [CompareEntry]) {
        self.left = left
        self.right = right
        self.options = options
        self.entries = entries
        summary = CompareSummary(entries)
    }

    /// The folder on `side`.
    public func location(_ side: CompareSide) -> Location {
        side == .left ? left : right
    }
}
