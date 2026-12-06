import Foundation

/// The part of a ``SearchQuery`` that Spotlight evaluates, as plain `Sendable` values.
///
/// Spotlight only narrows the candidates: it always matches case-insensitively and by word for
/// content, and every candidate is checked again with our own matchers (see ``SearchPlan``). So
/// Spotlight can only lose results (e.g. content not indexed yet), never add wrong ones.
struct SpotlightCriteria: Hashable, Sendable {
    /// `LIKE` patterns for `kMDItemFSName`, any of which may match. Empty = any name.
    let nameLikes: [String]
    /// A `LIKE` pattern for `kMDItemTextContent`, if content is searched.
    let contentLike: String?

    /// Why Spotlight can't answer `query`, judging by the query alone (the volume is checked separately).
    static func fallbackReason(for query: SearchQuery) -> IndexFallbackReason? {
        let name = query.name.flatMap { $0.text.isEmpty ? nil : $0 }
        let content = query.content.flatMap { $0.text.isEmpty ? nil : $0 }
        if !query.allowsIndex {
            return .turnedOff
        }
        if name == nil, content == nil {
            return .noPattern
        }
        if name?.mode == .regex {
            return .regexName
        }
        if let name, name.mode == .glob, Glob.hasCharacterClass(name.text) {
            return .characterClass
        }
        if content?.isRegex == true {
            return .regexContent
        }
        if query.filters.includesHidden {
            return .hiddenFiles
        }
        return nil
    }

    /// Criteria for a query that passed ``fallbackReason(for:)``.
    init(_ query: SearchQuery) {
        if let name = query.name, !name.text.isEmpty {
            switch name.mode {
            case .substring:
                nameLikes = ["*" + Self.escapeLike(name.text) + "*"]
            case .glob, .regex:
                // Glob wildcards `*` and `?` mean the same in `LIKE`; only backslashes need escaping.
                nameLikes = name.text.split(separator: ";")
                    .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\", with: "\\\\") }
                    .filter { !$0.isEmpty }
            }
        } else {
            nameLikes = []
        }
        contentLike = query.content.flatMap { $0.text.isEmpty ? nil : "*" + Self.escapeLike($0.text) + "*" }
    }

    /// The metadata predicate. Values are passed as format arguments, never spliced into the
    /// format string, so user text can't change the query's structure.
    func makePredicate() -> NSPredicate {
        var parts: [NSPredicate] = []
        let names = nameLikes.map { NSPredicate(format: "%K LIKE[c] %@", NSMetadataItemFSNameKey, $0) }
        if names.count == 1 {
            parts += names
        } else if names.count > 1 {
            parts.append(NSCompoundPredicate(orPredicateWithSubpredicates: names))
        }
        if let contentLike {
            parts.append(NSPredicate(format: "%K LIKE[c] %@", "kMDItemTextContent", contentLike))
        }
        if parts.isEmpty {
            return NSPredicate(format: "%K LIKE %@", NSMetadataItemFSNameKey, "*")
        }
        return parts.count == 1 ? parts[0] : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
    }

    /// Escapes `LIKE` wildcards so user text is matched literally.
    static func escapeLike(_ text: String) -> String {
        var result = ""
        for character in text {
            if character == "*" || character == "?" || character == "\\" {
                result.append("\\")
            }
            result.append(character)
        }
        return result
    }
}
