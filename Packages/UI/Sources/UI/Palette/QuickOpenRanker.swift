/// A Quick Open result: an entry and the characters of its relative path that matched.
public struct QuickOpenResult: Hashable, Sendable, Identifiable {
    /// The entry.
    public let entry: QuickOpenEntry
    /// The match on ``QuickOpenEntry/relativePath``.
    public let match: FuzzyMatch

    public var id: String {
        entry.relativePath
    }
}

/// Ranks Quick Open entries with ``FuzzyMatcher``. A match inside the file name counts double,
/// so `main` finds `main.swift` before `domain/Info.plist`.
enum QuickOpenRanker {
    /// The best `limit` results for `query`. With an empty query, the first entries (shallowest)
    /// in listing order.
    ///
    /// `@concurrent` runs it on the global executor even when awaited from the main actor, so ranking
    /// 20k paths never blocks the UI. It checks for cancellation as the user keeps typing.
    @concurrent
    static func rank(_ entries: [QuickOpenEntry], query: String, limit: Int) async -> [QuickOpenResult] {
        let matcher = FuzzyMatcher(query)
        guard !matcher.isEmpty else {
            return entries.prefix(limit).map { QuickOpenResult(entry: $0, match: FuzzyMatch(score: 0, positions: [])) }
        }
        var results: [QuickOpenResult] = []
        for (index, entry) in entries.enumerated() {
            if index.isMultiple(of: 512), Task.isCancelled {
                return []
            }
            if let match = score(entry, matcher) {
                results.append(QuickOpenResult(entry: entry, match: match))
            }
        }
        results.sort { lhs, rhs in
            if lhs.match.score != rhs.match.score {
                return lhs.match.score > rhs.match.score
            }
            if lhs.entry.relativePath.count != rhs.entry.relativePath.count {
                return lhs.entry.relativePath.count < rhs.entry.relativePath.count
            }
            return lhs.entry.relativePath < rhs.entry.relativePath
        }
        return Array(results.prefix(limit))
    }

    /// The name match (doubled, positions moved into the path) if the name matches, otherwise the
    /// match on the whole relative path.
    static func score(_ entry: QuickOpenEntry, _ matcher: FuzzyMatcher) -> FuzzyMatch? {
        if let nameMatch = matcher.match(entry.item.name) {
            return nameMatch.shifted(by: entry.nameOffset, bonus: nameMatch.score)
        }
        return matcher.match(entry.relativePath)
    }
}
