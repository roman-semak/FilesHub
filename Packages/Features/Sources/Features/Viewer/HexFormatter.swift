import Foundation

/// Formats bytes as a classic hex dump: offset, 16 bytes in hex, then the printable ASCII.
///
///     00000000  48 65 6C 6C 6F 0A 00 FF  01 02 03 04 05 06 07 08  |Hello...........|
public enum HexFormatter {
    /// Bytes per line.
    public static let bytesPerLine = 16

    /// The dump of `data`, whose first byte is at `offset` in the file. Lines end with `\n`.
    public static func format(_ data: Data, offset: Int64 = 0) -> String {
        let bytes = [UInt8](data)
        var output = ""
        output.reserveCapacity((bytes.count / bytesPerLine + 1) * 80)
        for lineStart in stride(from: 0, to: bytes.count, by: bytesPerLine) {
            let chunk = bytes[lineStart ..< min(lineStart + bytesPerLine, bytes.count)]
            output += line(chunk, offset: offset + Int64(lineStart))
            output += "\n"
        }
        return output
    }

    /// One line of the dump.
    static func line(_ bytes: ArraySlice<UInt8>, offset: Int64) -> String {
        var hex = ""
        for (index, byte) in bytes.enumerated() {
            hex += index == 8 ? "  " : index == 0 ? "" : " "
            hex += hexByte(byte)
        }
        let width = bytesPerLine * 3 // two digits and a space per byte, plus the gap in the middle
        let padding = String(repeating: " ", count: max(0, width - hex.count))
        let ascii = String(bytes.map { (0x20 ..< 0x7F).contains($0) ? Character(UnicodeScalar($0)) : "." })
        return hexOffset(offset) + "  " + hex + padding + " |" + ascii + "|"
    }

    private static let digits = Array("0123456789ABCDEF")

    private static func hexByte(_ byte: UInt8) -> String {
        String([digits[Int(byte >> 4)], digits[Int(byte & 0x0F)]])
    }

    private static func hexOffset(_ offset: Int64) -> String {
        let text = String(offset, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, 8 - text.count)) + text
    }
}
