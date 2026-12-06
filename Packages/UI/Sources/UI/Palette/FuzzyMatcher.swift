import Foundation

/// A successful fuzzy match: how good it is and which characters matched.
public struct FuzzyMatch: Hashable, Sendable {
    /// Higher is better. Only comparable between matches of the same query.
    public let score: Int
    /// Offsets (in `Character`s) of the matched characters in the candidate, ascending.
    public let positions: [Int]

    /// The matched characters as ranges of `Character` offsets, merged where they are adjacent
    /// (for highlighting).
    public var ranges: [Range<Int>] {
        var result: [Range<Int>] = []
        for position in positions {
            if let last = result.last, last.upperBound == position {
                result[result.count - 1] = last.lowerBound ..< position + 1
            } else {
                result.append(position ..< position + 1)
            }
        }
        return result
    }

    /// The same match moved `offset` characters to the right (a name matched inside a longer path).
    func shifted(by offset: Int, bonus: Int = 0) -> FuzzyMatch {
        FuzzyMatch(score: score + bonus, positions: positions.map { $0 + offset })
    }
}

/// Fuzzy matching for the command palette and Quick Open: the query's characters must appear in
/// the candidate in order (a subsequence). Matching ignores case and diacritics ("e" finds "é").
///
/// Among all ways to place the query, the best scoring one wins (dynamic programming, like fzf):
/// characters at word starts, runs of consecutive characters and a match at the very start score
/// higher; gaps between matched characters cost a little.
public struct FuzzyMatcher: Sendable {
    /// Score of every matched character.
    static let matchScore = 16
    /// Extra for a character right after the previous matched one.
    static let consecutiveBonus = 12
    /// Extra for a character that starts a word (after a separator, or a camelCase hump).
    static let wordStartBonus = 10
    /// Extra when the first query character matches the candidate's first character.
    static let prefixBonus = 14
    /// Cost of starting a gap between two matched characters.
    static let gapStartPenalty = 3
    /// Cost of every further skipped character in a gap.
    static let gapExtensionPenalty = 1
    /// Cost of each character skipped before the first match (capped).
    static let leadingPenalty = 1
    static let maxLeadingPenalty = 8

    private let query: [Character]

    /// Prepares `query`. Whitespace is ignored, so "new fo" finds "New Folder".
    public init(_ query: String) {
        self.query = Self.fold(query).filter { !$0.isWhitespace }
    }

    /// Whether the query is empty (everything matches with score 0).
    public var isEmpty: Bool {
        query.isEmpty
    }

    /// The best match of the query in `candidate`, or `nil` if it isn't a subsequence.
    public func match(_ candidate: String) -> FuzzyMatch? {
        guard !query.isEmpty else { return FuzzyMatch(score: 0, positions: []) }
        let original = Array(candidate)
        let folded = Self.fold(candidate)
        // Folding is per character, so both arrays line up.
        guard folded.count == original.count, Self.isSubsequence(query, of: folded) else { return nil }
        return bestMatch(in: folded, bonuses: Self.bonuses(original))
    }

    /// The candidate folded for comparison, one `Character` per original character.
    static func fold(_ text: String) -> [Character] {
        text.map { character in
            let folded = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return folded.first ?? character
        }
    }

    private static func isSubsequence(_ query: [Character], of text: [Character]) -> Bool {
        var index = 0
        for character in text where character == query[index] {
            index += 1
            if index == query.count {
                return true
            }
        }
        return false
    }

    /// Word-start bonus for every candidate position.
    static func bonuses(_ text: [Character]) -> [Int] {
        text.indices.map { index in
            guard index > 0 else { return wordStartBonus }
            let previous = text[index - 1]
            let current = text[index]
            let afterSeparator = !previous.isLetter && !previous.isNumber
            let camelHump = previous.isLowercase && current.isUppercase
            let digitStart = !previous.isNumber && current.isNumber
            return afterSeparator || camelHump || digitStart ? wordStartBonus : 0
        }
    }

    /// Dynamic programming over (query index, candidate index). `best[i][j]` is the best score with
    /// query character `i` placed at candidate position `j`; `from[i][j]` remembers where `i - 1` went.
    private func bestMatch(in text: [Character], bonuses: [Int]) -> FuzzyMatch? {
        let rows = query.count
        let columns = text.count
        let impossible = Int.min / 4
        var best = [[Int]](repeating: [Int](repeating: impossible, count: columns), count: rows)
        var from = [[Int]](repeating: [Int](repeating: -1, count: columns), count: rows)
        for column in 0 ..< columns where text[column] == query[0] {
            let leading = min(column * Self.leadingPenalty, Self.maxLeadingPenalty)
            let prefix = column == 0 ? Self.prefixBonus : 0
            best[0][column] = Self.matchScore + bonuses[column] + prefix - leading
        }
        if rows > 1 {
            for row in 1 ..< rows {
                fill(row: row, text: text, bonuses: bonuses, best: &best, from: &from)
            }
        }
        return backtrack(best: best, from: from)
    }

    private func fill(row: Int, text: [Character], bonuses: [Int], best: inout [[Int]], from: inout [[Int]]) {
        let impossible = Int.min / 4
        // Best score for a placement of `row - 1` at least two characters back, gap costs included.
        var gapBest = impossible
        var gapFrom = -1
        for column in row ..< text.count {
            if column >= 2 {
                let candidate = best[row - 1][column - 2] - Self.gapStartPenalty
                if gapBest != impossible {
                    gapBest -= Self.gapExtensionPenalty
                }
                if candidate > gapBest {
                    gapBest = candidate
                    gapFrom = column - 2
                }
            }
            guard text[column] == query[row] else { continue }
            let adjacent = best[row - 1][column - 1]
            let viaAdjacent = adjacent == impossible ? impossible : adjacent + Self.consecutiveBonus
            let previous = max(viaAdjacent, gapBest)
            guard previous > impossible else { continue }
            best[row][column] = previous + Self.matchScore + bonuses[column]
            from[row][column] = viaAdjacent >= gapBest ? column - 1 : gapFrom
        }
    }

    private func backtrack(best: [[Int]], from: [[Int]]) -> FuzzyMatch? {
        let last = query.count - 1
        guard let end = best[last].indices.max(by: { best[last][$0] < best[last][$1] }),
              best[last][end] > Int.min / 4 else { return nil }
        var positions = [end]
        var column = end
        for row in stride(from: last, to: 0, by: -1) {
            column = from[row][column]
            guard column >= 0 else { return nil }
            positions.append(column)
        }
        return FuzzyMatch(score: best[last][end], positions: positions.reversed())
    }
}
