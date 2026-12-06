import Foundation

/// Finds the first matching line in a file that arrives in chunks of any size.
///
/// Bytes are split into lines first and only complete lines are decoded and matched, so a match (or
/// a multi-byte character) that spans two chunks is still found. A "line" longer than
/// ``maxLineLength`` is matched in pieces that overlap by ``overlap`` bytes.
///
/// The encoding is chosen once from the first ``sniffLength`` bytes: a byte-order mark selects
/// UTF-8 or UTF-16; otherwise a NUL byte means a binary file (skipped, like `grep`/`git` do), and
/// anything else is read as UTF-8, falling back to ``fallbackEncoding`` for lines that aren't valid UTF-8.
struct LineScanner {
    enum Step: Equatable {
        case needMore
        case match(ContentMatch)
        case binary
    }

    enum Encoding {
        case utf8
        case utf16LE
        case utf16BE

        var unitWidth: Int {
            self == .utf8 ? 1 : 2
        }
    }

    static let sniffLength = 8192
    static let maxLineLength = 1 << 20
    static let overlap = 4096

    let matcher: LineMatcher
    let fallbackEncoding: String.Encoding
    private(set) var encoding: Encoding?
    private var buffer: [UInt8] = []
    /// Where to continue looking for a newline in `buffer`.
    private var scanFrom = 0
    /// 1-based number of the line being collected in `buffer`.
    private var lineNumber = 1

    /// - Parameter fallbackEncoding: for lines that aren't UTF-8. Windows-1251 by default: it decodes
    ///   every byte and covers Cyrillic text from old Windows editors (en/uk users).
    init(matcher: LineMatcher, fallbackEncoding: String.Encoding = .windowsCP1251) {
        self.matcher = matcher
        self.fallbackEncoding = fallbackEncoding
    }

    /// Adds the next chunk. Returns a match as soon as one complete line matches.
    mutating func feed(_ chunk: Data) -> Step {
        buffer.append(contentsOf: chunk)
        if encoding == nil {
            guard buffer.count >= Self.sniffLength else { return .needMore }
            if let binary = sniff() {
                return binary
            }
        }
        return scanLines(isEnd: false)
    }

    /// The file ended: matches the last line, which has no newline.
    mutating func finish() -> Step {
        if encoding == nil, let binary = sniff() {
            return binary
        }
        return scanLines(isEnd: true)
    }

    // MARK: Private

    /// Picks the encoding. Returns `.binary` if the file is binary.
    private mutating func sniff() -> Step? {
        let head = buffer.prefix(Self.sniffLength)
        if head.starts(with: [0xEF, 0xBB, 0xBF]) {
            buffer.removeFirst(3)
            encoding = .utf8
        } else if head.starts(with: [0xFF, 0xFE]) {
            buffer.removeFirst(2)
            encoding = .utf16LE
        } else if head.starts(with: [0xFE, 0xFF]) {
            buffer.removeFirst(2)
            encoding = .utf16BE
        } else if head.contains(0) {
            return .binary
        } else {
            encoding = .utf8
        }
        return nil
    }

    private mutating func scanLines(isEnd: Bool) -> Step {
        let width = encoding?.unitWidth ?? 1
        var start = 0
        defer {
            buffer.removeFirst(start)
            scanFrom = max(0, scanFrom - start)
        }
        while let newline = nextNewline(from: max(start, scanFrom), lineStart: start) {
            if let match = match(buffer[start ..< newline]) {
                return .match(match)
            }
            start = newline + width
            scanFrom = start
            lineNumber += 1
        }
        let rest = buffer.count - start
        if isEnd, rest > 0 {
            return match(buffer[start...]).map(Step.match) ?? .needMore
        }
        if rest > Self.maxLineLength {
            // A huge line: match what we have and keep an overlap, so a match across the cut is found.
            if let match = match(buffer[start...]) {
                return .match(match)
            }
            // Moved by whole code units, so UTF-16 stays aligned.
            start += (rest - Self.overlap) / width * width
        }
        scanFrom = start + (buffer.count - start) / width * width
        return .needMore
    }

    /// The offset of the next newline unit at or after `from`, aligned to the line start for UTF-16.
    private func nextNewline(from: Int, lineStart: Int) -> Int? {
        switch encoding {
        case .utf16LE, .utf16BE:
            var index = from + (from - lineStart) % 2
            let newline: (UInt8, UInt8) = encoding == .utf16LE ? (0x0A, 0) : (0, 0x0A)
            while index + 1 < buffer.count {
                if buffer[index] == newline.0, buffer[index + 1] == newline.1 {
                    return index
                }
                index += 2
            }
            return nil
        case .utf8, nil:
            return buffer[from...].firstIndex(of: 0x0A)
        }
    }

    private func match(_ bytes: ArraySlice<UInt8>) -> ContentMatch? {
        var line = decode(bytes)
        if line.hasSuffix("\r") {
            line.removeLast()
        }
        guard let range = matcher.firstMatch(in: line) else { return nil }
        return ContentMatch(lineNumber: lineNumber, preview: LineMatcher.preview(of: line, around: range))
    }

    private func decode(_ bytes: ArraySlice<UInt8>) -> String {
        switch encoding {
        case .utf16LE: String(bytes: bytes, encoding: .utf16LittleEndian) ?? ""
        case .utf16BE: String(bytes: bytes, encoding: .utf16BigEndian) ?? ""
        case .utf8, nil:
            String(bytes: bytes, encoding: .utf8)
                ?? String(bytes: bytes, encoding: fallbackEncoding)
                ?? String(bytes: bytes, encoding: .isoLatin1) ?? "" // Latin-1 decodes any bytes
        }
    }
}
