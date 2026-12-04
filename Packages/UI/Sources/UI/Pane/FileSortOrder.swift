import Core
import Foundation

/// Column a pane is sorted by.
public enum SortKey: String, CaseIterable, Sendable {
    /// File name, in Finder order ("file2" before "file10").
    case name
    /// Size in bytes. Folders have no size and sort as smallest.
    case size
    /// Last modification date.
    case modified
}

/// How a pane orders its rows. It is a value type with no UI dependency, so sorting can run off the main actor.
public struct FileSortOrder: Hashable, Sendable {
    /// Primary column.
    public var key: SortKey
    /// Direction of the primary column.
    public var ascending: Bool
    /// Keep folders above files regardless of direction (Finder and Total Commander default).
    public var foldersFirst: Bool

    /// Creates a sort order. The default is by name, ascending, folders first.
    public init(key: SortKey = .name, ascending: Bool = true, foldersFirst: Bool = true) {
        self.key = key
        self.ascending = ascending
        self.foldersFirst = foldersFirst
    }

    /// Returns `items` sorted by this order. The order is deterministic, even for equal names.
    public func sorted(_ items: [FileItem]) -> [FileItem] {
        items.sorted(by: areInIncreasingOrder)
    }

    /// The comparator behind ``sorted(_:)``.
    public func areInIncreasingOrder(_ lhs: FileItem, _ rhs: FileItem) -> Bool {
        if foldersFirst {
            let lhsIsFolder = lhs.kind == .directory
            if lhsIsFolder != (rhs.kind == .directory) {
                return lhsIsFolder
            }
        }
        let primary: ComparisonResult = switch key {
        case .name: .orderedSame // handled by the name comparison below, in the column's direction
        case .size: Self.compare(lhs.size ?? -1, rhs.size ?? -1)
        case .modified: Self.compare(lhs.modified ?? .distantPast, rhs.modified ?? .distantPast)
        }
        if primary != .orderedSame {
            return primary == (ascending ? .orderedAscending : .orderedDescending)
        }
        // Names break ties for other columns, always ascending, like Finder.
        let byName = lhs.name.localizedStandardCompare(rhs.name)
        if byName != .orderedSame {
            let nameAscending = key == .name ? ascending : true
            return byName == (nameAscending ? .orderedAscending : .orderedDescending)
        }
        // Equal under localized comparison (e.g. NFC/NFD twins on SFTP): fall back to bytes for a stable order.
        return lhs.path.string.utf8.lexicographicallyPrecedes(rhs.path.string.utf8)
    }

    private static func compare<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
        lhs < rhs ? .orderedAscending : (lhs > rhs ? .orderedDescending : .orderedSame)
    }
}
