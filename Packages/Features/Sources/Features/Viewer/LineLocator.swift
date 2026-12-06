import Foundation

/// Line numbers in text, for "Go to Line" and the status bar. Lines are counted from 1 and end at
/// `\n` (the editor's text is normalised to `\n`).
public enum LineLocator {
    /// The UTF-16 location where line `line` starts, or the end of the text if it has fewer lines.
    public static func location(ofLine line: Int, in text: NSString) -> Int {
        var current = 1
        var location = 0
        while current < max(1, line), location < text.length {
            let found = text.range(
                of: "\n",
                options: .literal,
                range: NSRange(location: location, length: text.length - location)
            )
            guard found.location != NSNotFound else { return text.length }
            location = NSMaxRange(found)
            current += 1
        }
        return location
    }

    /// The 1-based line number of `location`.
    public static func line(at location: Int, in text: NSString) -> Int {
        let end = min(max(0, location), text.length)
        var count = 1
        var searchFrom = 0
        while searchFrom < end {
            let found = text.range(
                of: "\n",
                options: .literal,
                range: NSRange(location: searchFrom, length: end - searchFrom)
            )
            guard found.location != NSNotFound else { break }
            count += 1
            searchFrom = NSMaxRange(found)
        }
        return count
    }
}
