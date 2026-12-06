import Core
import Foundation

/// Filters applied to every candidate, whichever engine runs the search.
public struct SearchFilters: Hashable, Sendable {
    /// Which kinds of entries can be results.
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        /// Files and folders.
        case any
        /// Everything that isn't a folder (files, links, other).
        case files
        /// Only folders.
        case folders
    }

    /// The default limit for content search: bigger files are skipped.
    public static let defaultMaxContentFileSize: Int64 = 50 * 1024 * 1024

    /// Which kinds of entries can be results.
    public var kind: Kind
    /// Smallest file size in bytes. Folders (no size) never pass a size filter.
    public var minSize: Int64?
    /// Largest file size in bytes.
    public var maxSize: Int64?
    /// Only items modified at or after this date.
    public var modifiedAfter: Date?
    /// Only items modified at or before this date.
    public var modifiedBefore: Date?
    /// Whether hidden items (dotfiles) are results and hidden folders are searched.
    public var includesHidden: Bool
    /// How deep to go: 1 = only the root's direct children; `nil` = no limit.
    public var maxDepth: Int?
    /// Name globs to leave out, e.g. `node_modules` or `*.o`. A matching folder isn't searched at all.
    /// Matching ignores case.
    public var excludedNames: [String]
    /// Files bigger than this are not searched for content (a file of unknown size is read up to it).
    public var maxContentFileSize: Int64

    /// Creates filters; the defaults let everything through except hidden items.
    public init(
        kind: Kind = .any,
        minSize: Int64? = nil,
        maxSize: Int64? = nil,
        modifiedAfter: Date? = nil,
        modifiedBefore: Date? = nil,
        includesHidden: Bool = false,
        maxDepth: Int? = nil,
        excludedNames: [String] = [],
        maxContentFileSize: Int64 = SearchFilters.defaultMaxContentFileSize
    ) {
        self.kind = kind
        self.minSize = minSize
        self.maxSize = maxSize
        self.modifiedAfter = modifiedAfter
        self.modifiedBefore = modifiedBefore
        self.includesHidden = includesHidden
        self.maxDepth = maxDepth
        self.excludedNames = excludedNames
        self.maxContentFileSize = maxContentFileSize
    }

    /// Whether `item` passes the kind, size and date filters (hidden and exclusions are checked
    /// separately, because they also prune folders).
    func accepts(_ item: FileItem) -> Bool {
        switch kind {
        case .any: break
        case .files: if item.kind == .directory {
                return false
            }
        case .folders: if item.kind != .directory {
                return false
            }
        }
        return acceptsSize(item.size) && acceptsDate(item.modified)
    }

    private func acceptsSize(_ size: Int64?) -> Bool {
        guard minSize != nil || maxSize != nil else { return true }
        guard let size else { return false }
        return size >= (minSize ?? 0) && size <= (maxSize ?? .max)
    }

    private func acceptsDate(_ date: Date?) -> Bool {
        guard modifiedAfter != nil || modifiedBefore != nil else { return true }
        guard let date else { return false }
        return date >= (modifiedAfter ?? .distantPast) && date <= (modifiedBefore ?? .distantFuture)
    }
}
