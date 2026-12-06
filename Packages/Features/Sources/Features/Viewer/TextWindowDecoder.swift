import Foundation

/// A piece of a large text file, decoded for display.
public struct TextWindow: Hashable, Sendable {
    /// The decoded text.
    public var text: String
    /// The bytes of the file the text came from. The next window starts at `byteRange.upperBound`.
    public var byteRange: Range<Int64>

    /// Creates a window.
    public init(text: String, byteRange: Range<Int64>) {
        self.text = text
        self.byteRange = byteRange
    }
}

/// Turns raw bytes from the middle of a file into text without broken characters at the edges.
///
/// A window that starts mid-file is moved forward to the next whole character (and, with
/// `trim.start`, to the next line); one that ends mid-file is cut at the last whole character
/// (with `trim.end`, after the last line break). So consecutive windows join exactly.
public enum TextWindowDecoder {
    /// Which edges of a window are moved to whole lines.
    public struct LineTrim: Hashable, Sendable {
        /// Start at the next line (ignored at the start of the file).
        public var start: Bool
        /// End after the last line break (ignored at the end of the file).
        public var end: Bool

        /// Creates a value.
        public init(start: Bool, end: Bool) {
            self.start = start
            self.end = end
        }
    }

    /// Decodes `data`, which holds the file's bytes starting at `start`.
    /// - Parameters:
    ///   - fileSize: the file's size, to know whether the window reaches the end.
    ///   - trim: which edges to move to whole lines.
    public static func decode(
        _ data: Data,
        at start: Int64,
        fileSize: Int64,
        encoding detected: DetectedEncoding,
        trim: LineTrim
    ) -> TextWindow {
        let bytes = [UInt8](data)
        let encoding = detected.encoding
        var lower = 0
        var upper = bytes.count
        // Skip the BOM, then align to a character boundary.
        if start < Int64(detected.bomLength) {
            lower = min(upper, detected.bomLength - Int(start))
        }
        let unit = encoding.codeUnitSize
        let misalignment = Int((start + Int64(lower) - Int64(detected.bomLength)) % Int64(unit) + Int64(unit)) % unit
        lower = min(upper, misalignment == 0 ? lower : lower + unit - misalignment)
        lower = skipPartialCharacter(bytes, from: lower, to: upper, encoding: encoding)
        let reachesEnd = start + Int64(upper) >= fileSize
        if !reachesEnd {
            upper = lower + (upper - lower) / unit * unit
            upper = dropPartialCharacter(bytes, from: lower, to: upper, encoding: encoding)
        }
        if trim.start, start + Int64(lower) > Int64(detected.bomLength),
           let lineStart = lineBreak(in: bytes, lower ..< upper, encoding: encoding, last: false)
        {
            lower = lineStart
        }
        if trim.end, !reachesEnd, let lineEnd = lineBreak(in: bytes, lower ..< upper, encoding: encoding, last: true) {
            upper = lineEnd
        }
        let text = encoding.decode(Data(bytes[lower ..< upper])) ?? ""
        return TextWindow(text: text, byteRange: (start + Int64(lower)) ..< (start + Int64(upper)))
    }

    /// The offset just after the first (or last) `\n` in `range`.
    static func lineBreak(in bytes: [UInt8], _ range: Range<Int>, encoding: TextEncoding, last: Bool) -> Int? {
        let unit = encoding.codeUnitSize
        let offsets = stride(from: range.lowerBound, to: range.upperBound - unit + 1, by: unit)
        let isBreak: (Int) -> Bool = { index in
            switch encoding {
            case .utf16LittleEndian: bytes[index] == 0x0A && bytes[index + 1] == 0
            case .utf16BigEndian: bytes[index] == 0 && bytes[index + 1] == 0x0A
            default: bytes[index] == 0x0A
            }
        }
        let found = last ? offsets.reversed().first(where: isBreak) : offsets.first(where: isBreak)
        return found.map { $0 + unit }
    }

    /// Skips UTF-8 continuation bytes and UTF-16 low surrogates at the start.
    private static func skipPartialCharacter(
        _ bytes: [UInt8],
        from lower: Int,
        to upper: Int,
        encoding: TextEncoding
    ) -> Int {
        var index = lower
        switch encoding {
        case .utf8:
            while index < upper, index - lower < 3, (0x80 ... 0xBF).contains(bytes[index]) {
                index += 1
            }
        case .utf16LittleEndian, .utf16BigEndian:
            if index + 1 < upper, isSurrogate(bytes, at: index, encoding: encoding, low: true) {
                index += 2
            }
        default:
            break
        }
        return index
    }

    /// Cuts an unfinished UTF-8 sequence or a lone UTF-16 high surrogate at the end.
    private static func dropPartialCharacter(
        _ bytes: [UInt8],
        from lower: Int,
        to upper: Int,
        encoding: TextEncoding
    ) -> Int {
        switch encoding {
        case .utf8:
            // Find the lead byte of the last character and check it is complete.
            var index = upper - 1
            while index >= lower, upper - index <= 4, (0x80 ... 0xBF).contains(bytes[index]) {
                index -= 1
            }
            guard index >= lower, bytes[index] >= 0xC0 else { return upper }
            let length = bytes[index] >= 0xF0 ? 4 : bytes[index] >= 0xE0 ? 3 : 2
            return index + length > upper ? index : upper
        case .utf16LittleEndian, .utf16BigEndian:
            if upper - 2 >= lower, isSurrogate(bytes, at: upper - 2, encoding: encoding, low: false) {
                return upper - 2
            }
            return upper
        default:
            return upper
        }
    }

    private static func isSurrogate(_ bytes: [UInt8], at index: Int, encoding: TextEncoding, low: Bool) -> Bool {
        let high = encoding == .utf16LittleEndian ? bytes[index + 1] : bytes[index]
        return low ? (0xDC ... 0xDF).contains(high) : (0xD8 ... 0xDB).contains(high)
    }
}
