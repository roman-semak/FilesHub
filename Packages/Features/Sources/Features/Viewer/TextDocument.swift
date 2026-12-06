import Core
import Foundation

/// A text file loaded whole, ready for the editor.
///
/// `text` always uses `\n` line breaks and has no BOM; ``encoding`` and ``lineEnding`` remember
/// what the file had, so saving writes it back the same way.
public struct TextDocument: Sendable, Equatable {
    /// The file.
    public let path: VFSPath
    /// The content, with `\n` line breaks.
    public var text: String
    /// The file's encoding and whether it had a BOM.
    public var encoding: DetectedEncoding
    /// The file's line breaks.
    public var lineEnding: LineEnding
    /// The file as it was when loaded or last saved.
    public var stamp: FileStamp

    /// Creates a document.
    public init(path: VFSPath, text: String, encoding: DetectedEncoding, lineEnding: LineEnding, stamp: FileStamp) {
        self.path = path
        self.text = text
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.stamp = stamp
    }

    /// The bytes to save for `text` (with `\n` breaks): BOM, line endings and encoding as loaded.
    /// - Throws: ``ViewerError/cannotEncode(encoding:)``.
    public func encoded(_ text: String) throws(ViewerError) -> Data {
        guard let body = encoding.encoding.encode(lineEnding.apply(to: text)) else {
            throw .cannotEncode(encoding: encoding.encoding.displayName)
        }
        guard encoding.hasBOM, let bom = encoding.encoding.byteOrderMark else { return body }
        return Data(bom) + body
    }

    /// Decodes a whole file's bytes. A `nil` encoding means: detect it.
    /// - Throws: ``ViewerError/cannotDecode(encoding:)``.
    public static func decode(
        _ data: Data, path: VFSPath, encoding: TextEncoding?, stamp: FileStamp
    ) throws(ViewerError) -> TextDocument {
        var detected = encoding.map { DetectedEncoding($0) } ?? EncodingDetector.detect(data)
        // A chosen encoding keeps a BOM the file really has.
        if let bom = detected.encoding.byteOrderMark {
            detected.hasBOM = data.starts(with: bom)
        }
        guard let raw = detected.encoding.decode(Data(data.dropFirst(detected.bomLength))) else {
            throw .cannotDecode(encoding: detected.encoding.displayName)
        }
        return TextDocument(
            path: path, text: LineEnding.normalize(raw), encoding: detected,
            lineEnding: LineEnding.detect(in: raw), stamp: stamp
        )
    }
}
