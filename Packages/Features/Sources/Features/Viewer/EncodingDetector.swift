import Foundation

/// The encoding a file seems to use, and whether it starts with a byte order mark.
public struct DetectedEncoding: Hashable, Sendable {
    /// The encoding.
    public var encoding: TextEncoding
    /// The file starts with the encoding's BOM. It's kept on save.
    public var hasBOM: Bool

    /// Creates a value.
    public init(_ encoding: TextEncoding, hasBOM: Bool = false) {
        self.encoding = encoding
        self.hasBOM = hasBOM
    }

    /// Length of the BOM in bytes (0 without one).
    public var bomLength: Int {
        hasBOM ? encoding.byteOrderMark?.count ?? 0 : 0
    }
}

/// Guesses the encoding of a file from its first bytes.
///
/// Order: a BOM decides; then UTF-16 without a BOM (lots of zero bytes on one side); then valid
/// UTF-8 (pure ASCII counts as UTF-8); otherwise a single-byte code page: Windows-1251 when the
/// non-ASCII bytes look like Cyrillic words, Windows-1252 otherwise. The user can always switch.
public enum EncodingDetector {
    /// Detects the encoding of `sample`, usually the first 64 KB of the file. A multi-byte UTF-8
    /// character cut off at the end of the sample is not an error.
    public static func detect(_ sample: Data) -> DetectedEncoding {
        let bytes = [UInt8](sample)
        if let bom = detectBOM(bytes) {
            return bom
        }
        // UTF-16 first: "A\0B\0" is valid UTF-8 too, but no real UTF-8 text is 40 % NUL bytes.
        if let utf16 = detectUTF16(bytes) {
            return DetectedEncoding(utf16)
        }
        if isValidUTF8(bytes, allowTruncatedEnd: true) {
            return DetectedEncoding(.utf8)
        }
        return DetectedEncoding(looksCyrillic(bytes) ? .windows1251 : .windows1252)
    }

    /// The encoding announced by a byte order mark at the start of `bytes`.
    static func detectBOM(_ bytes: [UInt8]) -> DetectedEncoding? {
        for encoding in [TextEncoding.utf8, .utf16LittleEndian, .utf16BigEndian] {
            if let bom = encoding.byteOrderMark, bytes.starts(with: bom) {
                return DetectedEncoding(encoding, hasBOM: true)
            }
        }
        return nil
    }

    /// Strict UTF-8 check: no overlong forms, no surrogates, nothing above U+10FFFF.
    static func isValidUTF8(_ bytes: [UInt8], allowTruncatedEnd: Bool) -> Bool {
        var index = 0
        while index < bytes.count {
            let lead = bytes[index]
            guard lead >= 0x80 else {
                index += 1
                continue
            }
            guard let (length, secondRange) = utf8Sequence(lead) else { return false }
            if index + length > bytes.count {
                return allowTruncatedEnd && continuationBytesValid(bytes, from: index, length, secondRange)
            }
            guard continuationBytesValid(bytes, from: index, length, secondRange) else { return false }
            index += length
        }
        return true
    }

    /// Length of a sequence starting with `lead`, and the allowed range of its second byte.
    private static func utf8Sequence(_ lead: UInt8) -> (Int, ClosedRange<UInt8>)? {
        switch lead {
        case 0xC2 ... 0xDF: (2, 0x80 ... 0xBF)
        case 0xE0: (3, 0xA0 ... 0xBF)
        case 0xE1 ... 0xEC, 0xEE ... 0xEF: (3, 0x80 ... 0xBF)
        case 0xED: (3, 0x80 ... 0x9F)
        case 0xF0: (4, 0x90 ... 0xBF)
        case 0xF1 ... 0xF3: (4, 0x80 ... 0xBF)
        case 0xF4: (4, 0x80 ... 0x8F)
        default: nil
        }
    }

    /// Checks the bytes after the lead byte at `start` that are present in `bytes`.
    private static func continuationBytesValid(
        _ bytes: [UInt8], from start: Int, _ length: Int, _ secondRange: ClosedRange<UInt8>
    ) -> Bool {
        let end = min(start + length, bytes.count)
        for offset in start + 1 ..< end {
            let allowed: ClosedRange<UInt8> = offset == start + 1 ? secondRange : 0x80 ... 0xBF
            if !allowed.contains(bytes[offset]) {
                return false
            }
        }
        return true
    }

    /// UTF-16 without a BOM: mostly-ASCII text has a zero in every other byte.
    static func detectUTF16(_ bytes: [UInt8]) -> TextEncoding? {
        let pairs = bytes.count / 2
        guard pairs >= 2 else { return nil }
        var zeroEven = 0
        var zeroOdd = 0
        for index in 0 ..< pairs * 2 where bytes[index] == 0 {
            if index.isMultiple(of: 2) {
                zeroEven += 1
            } else {
                zeroOdd += 1
            }
        }
        // Little endian ASCII: "A\0B\0" → zeros at odd offsets.
        if zeroOdd * 10 >= pairs * 4, zeroEven * 10 < pairs {
            return .utf16LittleEndian
        }
        if zeroEven * 10 >= pairs * 4, zeroOdd * 10 < pairs {
            return .utf16BigEndian
        }
        return nil
    }

    /// Cyrillic words in Windows-1251 are runs of bytes 0xC0–0xFF (А–я, plus Ії Єє Ґґ Ёё in
    /// 0xA0–0xBF), so high letters mostly sit next to other high letters. Western text has an
    /// accented letter here and there between ASCII ones ("café", "Grüße").
    static func looksCyrillic(_ bytes: [UInt8]) -> Bool {
        var highNextToHigh = 0
        var highNextToASCII = 0
        for (left, right) in zip(bytes, bytes.dropFirst()) {
            switch (letterClass(left), letterClass(right)) {
            case (.high, .high): highNextToHigh += 1
            case (.high, .ascii), (.ascii, .high): highNextToASCII += 1
            default: break
            }
        }
        return highNextToHigh > highNextToASCII
    }

    private enum LetterClass {
        case ascii, high, other
    }

    private static func letterClass(_ byte: UInt8) -> LetterClass {
        switch byte {
        case 0x41 ... 0x5A, 0x61 ... 0x7A: .ascii
        case 0xC0 ... 0xFF, 0xA5, 0xA8, 0xAA, 0xAF, 0xB2, 0xB3, 0xB4, 0xB8, 0xBA, 0xBF: .high
        default: .other
        }
    }
}
