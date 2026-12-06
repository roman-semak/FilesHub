import Foundation

/// What a file looks like from its first bytes: how the viewer should show it first.
public enum ViewerContentKind: Sendable, Hashable {
    /// Readable text in the detected encoding.
    case text(DetectedEncoding)
    /// An image format the system can draw.
    case image
    /// Anything else: shown as hex.
    case binary
}

/// Tells text, images and binary files apart.
public enum ContentSniffer {
    /// How many bytes to look at. Enough for encoding detection, cheap to read from a server.
    public static let sampleSize = 64 * 1024

    /// Classifies a file from `sample` (its first bytes). An empty file is UTF-8 text.
    public static func classify(_ sample: Data) -> ViewerContentKind {
        if isImage(sample) {
            return .image
        }
        let detected = EncodingDetector.detect(sample)
        return isBinary(sample, as: detected) ? .binary : .text(detected)
    }

    /// Image formats recognised by their signature (the extension may lie or be missing).
    public static func isImage(_ sample: Data) -> Bool {
        let bytes = [UInt8](sample.prefix(16))
        let signatures: [[UInt8]] = [
            [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], // PNG
            [0xFF, 0xD8, 0xFF], // JPEG
            Array("GIF87a".utf8), Array("GIF89a".utf8),
            [0x42, 0x4D], // BMP
            [0x49, 0x49, 0x2A, 0x00], [0x4D, 0x4D, 0x00, 0x2A], // TIFF
            [0x00, 0x00, 0x01, 0x00], // ICO
            Array("icns".utf8),
        ]
        if signatures.contains(where: { bytes.starts(with: $0) }) {
            return true
        }
        // RIFF....WEBP, and ISO media "ftyp" boxes for HEIC/AVIF.
        if bytes.count >= 12 {
            let tag = String(decoding: bytes[8 ..< 12], as: UTF8.self)
            if bytes.starts(with: Array("RIFF".utf8)), tag == "WEBP" {
                return true
            }
            let brand = String(decoding: bytes[4 ..< 12], as: UTF8.self)
            return ["ftypheic", "ftypheix", "ftypmif1", "ftypavif"].contains(brand)
        }
        return false
    }

    /// Binary means: a NUL byte where the encoding never has one, or many control characters
    /// that text files don't contain (anything below 0x20 except tab, line breaks, form feed, escape).
    public static func isBinary(_ sample: Data, as detected: DetectedEncoding) -> Bool {
        guard detected.encoding.codeUnitSize == 1 else {
            // UTF-16 has zero bytes by design; check that it decodes at all.
            let body = sample.dropFirst(detected.bomLength)
            let even = body.prefix(body.count - body.count % 2)
            // The sample may end in the middle of a surrogate pair: allow one cut-off unit.
            guard let text = detected.encoding.decode(Data(even)) ?? detected.encoding.decode(Data(even.dropLast(2)))
            else { return true }
            // Binary data full of zero bytes can pass for UTF-16; real text has few control characters.
            let scalars = text.unicodeScalars
            let controls = scalars.count { $0.value < 0x20 && ![0x09, 0x0A, 0x0C, 0x0D, 0x1B].contains($0.value) }
            return controls * 10 > scalars.count
        }
        var controls = 0
        for byte in sample {
            if byte == 0 {
                return true
            }
            if byte < 0x20, ![0x09, 0x0A, 0x0C, 0x0D, 0x1B].contains(byte) {
                controls += 1
            }
        }
        return controls * 10 > sample.count
    }
}
