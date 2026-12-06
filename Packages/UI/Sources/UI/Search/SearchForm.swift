import Core
import Features
import Foundation

/// The values of the search form, turned into a ``SearchQuery`` when a search starts.
public struct SearchForm: Equatable, Sendable {
    /// A modification-date range relative to now.
    public enum ModifiedWithin: String, CaseIterable, Sendable {
        case any, day, week, month, year

        /// The menu title.
        public var title: String {
            switch self {
            case .any: String(localized: "Any time", bundle: .module)
            case .day: String(localized: "Last 24 hours", bundle: .module)
            case .week: String(localized: "Last 7 days", bundle: .module)
            case .month: String(localized: "Last 30 days", bundle: .module)
            case .year: String(localized: "Last 365 days", bundle: .module)
            }
        }

        var seconds: TimeInterval? {
            switch self {
            case .any: nil
            case .day: 86400
            case .week: 7 * 86400
            case .month: 30 * 86400
            case .year: 365 * 86400
            }
        }
    }

    /// Name text; empty = any name.
    public var name = ""
    /// How the name text is matched.
    public var nameMode: NamePattern.Mode = .substring
    /// Whether the name match respects case.
    public var nameCaseSensitive = false
    /// Text to find in files; empty = no content search.
    public var content = ""
    /// Whether ``content`` is a regular expression.
    public var contentIsRegex = false
    /// Whether the content match respects case.
    public var contentCaseSensitive = false
    /// Files, folders or both.
    public var kind: SearchFilters.Kind = .any
    /// Modification date range.
    public var modifiedWithin: ModifiedWithin = .any
    /// Smallest size in KB.
    public var minSizeKB: Int?
    /// Largest size in KB.
    public var maxSizeKB: Int?
    /// Deepest level; `nil` = no limit.
    public var maxDepth: Int?
    /// Exclusion globs separated by `;`.
    public var excluded = ""
    /// Whether hidden items are included.
    public var includesHidden = false
    /// Content search skips files bigger than this many MB.
    public var maxContentSizeMB = Int(SearchFilters.defaultMaxContentFileSize / 1_048_576)
    /// Whether Spotlight may answer (on indexed local volumes).
    public var usesSpotlight = true

    /// Creates an empty form.
    public init() {}

    /// The query for searching `root`, as of `now`.
    public func query(root: VFSPath, now: Date = .now) -> SearchQuery {
        let filters = SearchFilters(
            kind: kind,
            minSize: minSizeKB.map { Int64(max(0, $0)) * 1024 },
            maxSize: maxSizeKB.map { Int64(max(0, $0)) * 1024 },
            modifiedAfter: modifiedWithin.seconds.map { now - $0 },
            includesHidden: includesHidden,
            maxDepth: maxDepth.map { max(1, $0) },
            excludedNames: excluded.split(separator: ";").map(String.init),
            maxContentFileSize: Int64(max(1, maxContentSizeMB)) * 1_048_576
        )
        return SearchQuery(
            root: root,
            name: name.isEmpty ? nil : NamePattern(name, mode: nameMode, isCaseSensitive: nameCaseSensitive),
            content: content.isEmpty
                ? nil
                : ContentPattern(content, isRegex: contentIsRegex, isCaseSensitive: contentCaseSensitive),
            filters: filters,
            allowsIndex: usesSpotlight
        )
    }
}
