import Foundation

/// Decides how much text to re-colour after an edit, so typing in a large file only re-runs the
/// highlighter over a few lines.
///
/// Normally that's the edited lines. Tokens that span lines make it bigger: if the edit is inside an
/// unclosed block comment or multi-line string, colouring starts at its opening delimiter; if the
/// edited lines contain a delimiter (or the edit was inside a multi-line token that may now have
/// lost its end), everything after the edit may change, so colouring runs to the end of the text.
public enum HighlightPlanner {
    /// The range to re-highlight.
    /// - Parameters:
    ///   - edited: the changed range in the text after the edit (`NSTextStorage.editedRange`).
    ///   - text: the text after the edit.
    ///   - wasInsideMultilineToken: the edit touched a token that continued past the edited lines.
    public static func range(
        toRehighlight edited: NSRange,
        in text: NSString,
        language: SyntaxLanguage,
        wasInsideMultilineToken: Bool = false
    ) -> NSRange {
        let safe = NSRange(location: min(edited.location, text.length), length: 0)
        let clamped = NSIntersectionRange(edited, NSRange(location: 0, length: text.length))
        let lines = text.lineRange(for: clamped.length > 0 ? clamped : safe)
        var start = lines.location
        var end = NSMaxRange(lines)
        let delimiters = language.blockDelimiters
        for (open, close) in delimiters {
            if let opener = unclosedOpener(open: open, close: close, before: lines.location, in: text) {
                // From the opener's line start: a "/*" inside a "//" comment must be seen as part of it.
                start = min(start, text.lineRange(for: NSRange(location: opener, length: 0)).location)
            }
        }
        let editedLines = text.substring(with: lines)
        let touchesDelimiter = delimiters.contains { editedLines.contains($0.open) || editedLines.contains($0.close) }
        if touchesDelimiter || wasInsideMultilineToken {
            end = text.length
        }
        return NSRange(location: start, length: end - start)
    }

    /// Where an `open` delimiter before `location` starts, if it isn't closed before `location`.
    static func unclosedOpener(open: String, close: String, before location: Int, in text: NSString) -> Int? {
        let head = NSRange(location: 0, length: location)
        if open == close {
            // Symmetric (""" or ```): an odd count before the location means one is still open.
            var count = 0
            var last: Int?
            var searchRange = head
            while true {
                let found = text.range(of: open, options: [], range: searchRange)
                guard found.location != NSNotFound else { break }
                count += 1
                last = found.location
                searchRange = NSRange(location: NSMaxRange(found), length: location - NSMaxRange(found))
            }
            return count % 2 == 1 ? last : nil
        }
        let opener = text.range(of: open, options: .backwards, range: head)
        guard opener.location != NSNotFound else { return nil }
        let afterOpener = NSRange(location: NSMaxRange(opener), length: location - NSMaxRange(opener))
        return text.range(of: close, options: [], range: afterOpener).location == NSNotFound ? opener.location : nil
    }
}
