import Testing
@testable import UI

/// Fuzzy scoring and highlight ranges for the palette and Quick Open.
@MainActor
struct FuzzyMatcherTests {
    private func score(_ query: String, _ candidate: String) -> Int? {
        FuzzyMatcher(query).match(candidate)?.score
    }

    /// Candidates in the order the matcher ranks them for `query`.
    private func ranked(_ query: String, _ candidates: [String]) -> [String] {
        let matcher = FuzzyMatcher(query)
        return candidates.compactMap { candidate in matcher.match(candidate).map { (candidate, $0.score) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    @Test func requiresASubsequence() {
        #expect(score("nf", "New Folder") != nil)
        #expect(score("fn", "New Folder") == nil)
        #expect(score("xyz", "New Folder") == nil)
    }

    @Test func emptyQueryMatchesEverything() {
        let match = FuzzyMatcher("  ").match("Anything")
        #expect(match?.score == 0)
        #expect(match?.positions.isEmpty == true)
    }

    @Test func ignoresCaseAndDiacritics() {
        #expect(score("CAFE", "café.txt") != nil)
        #expect(score("é", "Resume") != nil)
        #expect(score("звіт", "Звіт за рік.pdf") != nil)
        #expect(score("ї", "Київ") != nil)
        #expect(FuzzyMatcher("resume").match("Résumé.pdf")?.positions == [0, 1, 2, 3, 4, 5])
    }

    @Test func wordStartsBeatMiddleOfWords() {
        #expect(ranked("nf", ["Info Name", "New Folder"]) == ["New Folder", "Info Name"])
        #expect(ranked("ct", ["Connect", "Close Tab"]) == ["Close Tab", "Connect"])
    }

    @Test func camelCaseHumpsAreWordStarts() {
        let match = FuzzyMatcher("pvm").match("PaneViewModel.swift")
        #expect(match?.positions == [0, 4, 8])
    }

    @Test func consecutiveCharactersBeatScattered() {
        #expect(ranked("tab", ["Toggle All Borders", "New Tab"]) == ["New Tab", "Toggle All Borders"])
    }

    @Test func prefixMatchWins() throws {
        #expect(ranked("re", ["Move Here", "Reload", "Rename…"]).first == "Reload")
        #expect(try #require(score("rel", "Reload")) > #require(score("rel", "Go to Reload")))
    }

    @Test func picksTheBestPlacementNotTheFirst() {
        // A greedy match would take the "o" of "Copy" and the "t" of "to"; the best one is "Oth" in a row.
        let match = FuzzyMatcher("oth").match("Copy to Other Pane")
        #expect(match?.positions == [8, 9, 10])
    }

    @Test func rangesMergeAdjacentPositions() {
        let match = FuzzyMatch(score: 1, positions: [0, 1, 2, 5, 7, 8])
        #expect(match.ranges == [0 ..< 3, 5 ..< 6, 7 ..< 9])
        #expect(FuzzyMatcher("new f").match("New Folder")?.ranges == [0 ..< 3, 4 ..< 5])
    }

    @Test func highlightingUsesCharacterOffsets() {
        // "👍🏽" is one Character, so offsets after it stay right.
        let match = FuzzyMatcher("ab").match("👍🏽 a b")
        #expect(match?.positions == [2, 4])
        let text = PaletteRow.highlighted("👍🏽 a b", match?.ranges ?? [])
        #expect(String(text.characters) == "👍🏽 a b")
    }
}
