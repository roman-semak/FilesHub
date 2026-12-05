/// OpenSSH host pattern matching: `*` (any run of characters), `?` (one character),
/// a comma- or space-separated list, and `!pattern` negation (a negated match vetoes the list).
enum HostPattern {
    /// Whether `host` matches the pattern list (e.g. `*.example.com,!db.example.com`).
    static func matches(_ host: String, list patterns: [String]) -> Bool {
        var matched = false
        for raw in patterns where !raw.isEmpty {
            let negated = raw.hasPrefix("!")
            let pattern = negated ? String(raw.dropFirst()) : raw
            guard wildcardMatch(Array(host.lowercased()), Array(pattern.lowercased())) else { continue }
            if negated {
                return false
            }
            matched = true
        }
        return matched
    }

    /// Classic glob match with backtracking on the last `*`; linear for typical host names.
    private static func wildcardMatch(_ text: [Character], _ pattern: [Character]) -> Bool {
        var textIndex = 0, patternIndex = 0
        var starIndex: Int?, starText = 0
        while textIndex < text.count {
            if patternIndex < pattern.count, pattern[patternIndex] == "?" || pattern[patternIndex] == text[textIndex] {
                textIndex += 1
                patternIndex += 1
            } else if patternIndex < pattern.count, pattern[patternIndex] == "*" {
                starIndex = patternIndex
                starText = textIndex
                patternIndex += 1
            } else if let star = starIndex {
                patternIndex = star + 1
                starText += 1
                textIndex = starText
            } else {
                return false
            }
        }
        while patternIndex < pattern.count, pattern[patternIndex] == "*" {
            patternIndex += 1
        }
        return patternIndex == pattern.count
    }
}
