import Core
import Foundation

/// Applies ``RenameRules`` to one item at a time. Patterns and the regular expression are parsed
/// once, in `init`, so a preview of thousands of rows stays fast.
public struct RenameFormatter {
    private let rules: RenameRules
    private let namePattern: RenamePattern
    private let extensionPattern: RenamePattern
    private let regex: NSRegularExpression?
    private let template: String
    private let dateFormatter: DateFormatter
    private let timeFormatter: DateFormatter

    /// Parses the rules. Throws ``BatchRenameError`` for a bad pattern or regular expression.
    /// - Parameter timeZone: for `[D]` and `[T]` (tests pin it; the app uses the current one).
    public init(rules: RenameRules, timeZone: TimeZone = .current) throws(BatchRenameError) {
        self.rules = rules
        namePattern = try RenamePattern(rules.namePattern)
        extensionPattern = try RenamePattern(rules.extensionPattern)
        (regex, template) = try Self.compile(rules.replacement)
        dateFormatter = Self.formatter("yyyy-MM-dd", timeZone: timeZone)
        timeFormatter = Self.formatter("HH.mm.ss", timeZone: timeZone)
    }

    /// The new name of `item`, the `index`-th item of the batch (0-based; drives `[C]`).
    public func newName(for item: FileItem, index: Int) -> String {
        let isDirectory = item.kind == .directory
        let old = NameParts(item.name, isDirectory: isDirectory)
        var parts = NameParts(
            stem: render(namePattern, item: item, old: old, index: index),
            ext: render(extensionPattern, item: item, old: old, index: index)
        )
        switch rules.scope {
        case .name:
            parts.stem = rules.caseChange.apply(to: replace(in: parts.stem))
        case .ext:
            parts.ext = rules.caseChange.apply(to: replace(in: parts.ext))
        case .both:
            parts = NameParts(replace(in: parts.joined), isDirectory: isDirectory)
            parts.stem = rules.caseChange.apply(to: parts.stem)
            parts.ext = rules.caseChange.apply(to: parts.ext)
        }
        return parts.joined
    }

    private func render(_ pattern: RenamePattern, item: FileItem, old: NameParts, index: Int) -> String {
        var result = ""
        for token in pattern.tokens {
            switch token {
            case let .text(text): result += text
            case let .name(range): result += range.apply(to: old.stem)
            case let .ext(range): result += range.apply(to: old.ext)
            case let .counter(override): result += rules.counter.text(for: index, override: override)
            case .date: result += item.modified.map(dateFormatter.string(from:)) ?? ""
            case .time: result += item.modified.map(timeFormatter.string(from:)) ?? ""
            case .parent: result += item.path.parent.map { $0.isRoot ? "" : $0.name } ?? ""
            }
        }
        return result
    }

    private func replace(in text: String) -> String {
        guard let regex else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    /// Plain text is escaped into a regular expression, so both modes share one code path.
    private static func compile(
        _ replacement: TextReplacement
    ) throws(BatchRenameError) -> (NSRegularExpression?, String) {
        guard !replacement.find.isEmpty else { return (nil, "") }
        let isRegex = replacement.mode == .regex
        let pattern = isRegex ? replacement.find : NSRegularExpression.escapedPattern(for: replacement.find)
        let template = isRegex
            ? replacement.replace
            : NSRegularExpression.escapedTemplate(for: replacement.replace)
        do {
            let regex = try NSRegularExpression(
                pattern: pattern,
                options: replacement.caseSensitive ? [] : [.caseInsensitive]
            )
            return (regex, template)
        } catch {
            throw .invalidRegex(replacement.find)
        }
    }

    private static func formatter(_ format: String, timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        // Fixed digits whatever the user's locale and calendar (no Buddhist years, no Arabic digits).
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }
}
