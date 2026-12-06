import Foundation

/// A compiled ``NamePattern``. Built once per search, then used for every listed name.
///
/// `NSRegularExpression` is used instead of Swift's `Regex` because it is `Sendable` (matchers are
/// shared by concurrent listing tasks) and takes a runtime pattern string with ICU syntax.
struct NameMatcher: Sendable {
    private enum Storage: Sendable {
        case all
        case substring(String, String.CompareOptions)
        case regex(NSRegularExpression)
    }

    private let storage: Storage

    /// - Throws: ``SearchError/invalidPattern(_:reason:)`` for a broken regex or glob.
    init(_ pattern: NamePattern?) throws(SearchError) {
        guard let pattern, !pattern.text.isEmpty else {
            storage = .all
            return
        }
        switch pattern.mode {
        case .substring:
            storage = .substring(pattern.text, pattern.isCaseSensitive ? [] : [.caseInsensitive])
        case .glob:
            storage = try .regex(Self.compile(
                Glob.regexPattern(pattern.text),
                original: pattern.text,
                caseSensitive: pattern.isCaseSensitive
            ))
        case .regex:
            storage = try .regex(Self.compile(
                pattern.text,
                original: pattern.text,
                caseSensitive: pattern.isCaseSensitive
            ))
        }
    }

    /// A matcher for exclusion globs (case-insensitive), or `nil` when there are none.
    static func exclusions(_ globs: [String]) throws(SearchError) -> NameMatcher? {
        let cleaned = globs.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return nil }
        return try NameMatcher(NamePattern(cleaned.joined(separator: ";"), mode: .glob))
    }

    /// Whether `name` matches.
    func matches(_ name: String) -> Bool {
        switch storage {
        case .all:
            true
        case let .substring(text, options):
            name.range(of: text, options: options) != nil
        case let .regex(regex):
            regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
        }
    }

    static func compile(
        _ pattern: String, original: String, caseSensitive: Bool
    ) throws(SearchError) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive])
        } catch {
            throw .invalidPattern(original, reason: error.localizedDescription)
        }
    }
}

/// Shell-style wildcards converted to a regular expression.
enum Glob {
    /// The regex for a whole-name glob. `;` separates alternatives; `*` is any run of characters,
    /// `?` one character, `[abc]` / `[a-z]` / `[!abc]` a character class. Everything else is literal.
    static func regexPattern(_ glob: String) -> String {
        let alternatives = glob.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return "^(?:" + alternatives.map(convert).joined(separator: "|") + ")$"
    }

    /// Whether the glob uses a character class, which Spotlight's `LIKE` can't express.
    static func hasCharacterClass(_ glob: String) -> Bool {
        glob.contains("[")
    }

    private static func convert(_ glob: String) -> String {
        var result = ""
        var inClass = false
        var classStart = false
        let characters = Array(glob)
        for (index, character) in characters.enumerated() {
            if inClass {
                result += classCharacter(character, isFirst: classStart, inClass: &inClass)
                classStart = false
                continue
            }
            switch character {
            case "*": result += ".*"
            case "?": result += "."
            // A `[` without a closing `]` (after at least one character) is literal, like in most shells.
            case "[" where characters.dropFirst(index + 2).contains("]"):
                inClass = true
                classStart = true
                result += "["
            default: result += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        return result
    }

    private static func classCharacter(_ character: Character, isFirst: Bool, inClass: inout Bool) -> String {
        switch character {
        case "!" where isFirst, "^" where isFirst: return "^"
        case "]" where !isFirst:
            inClass = false
            return "]"
        case "\\", "[", "]", "&", "~": return "\\" + String(character)
        default: return String(character)
        }
    }
}
