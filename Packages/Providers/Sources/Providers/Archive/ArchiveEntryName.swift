import CoreFoundation
import Foundation

/// Decodes and checks entry names read from an archive.
enum ArchiveEntryName {
    /// The 8-bit "OEM" code page old zip tools used for names without the UTF-8 flag.
    enum LegacyEncoding: Sendable {
        /// IBM PC US (most Western zips).
        case cp437
        /// DOS Cyrillic (zips made on Ukrainian/Russian Windows).
        case cp866

        var stringEncoding: String.Encoding {
            let cfEncoding = switch self {
            case .cp437: CFStringEncodings.dosLatinUS
            case .cp866: CFStringEncodings.dosRussian
            }
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(cfEncoding.rawValue)
            ))
        }

        /// What Windows would have used for the user's languages, the way archivers guess it.
        static var forPreferredLanguages: LegacyEncoding {
            let cyrillic: Set = ["uk", "ru", "be", "bg", "sr", "kk", "mk"]
            let language = Locale.preferredLanguages.first.map { Locale(identifier: $0).language }
            return language?.languageCode.map { cyrillic.contains($0.identifier) } == true ? .cp866 : .cp437
        }
    }

    /// The entry's name as text. libarchive gives UTF-8 when the archive says what the name's
    /// charset is; otherwise only the raw bytes are known. Valid UTF-8 is taken as is, anything
    /// else is decoded with the legacy code page (which maps every byte, so it never fails).
    static func decode(utf8: UnsafePointer<CChar>?, raw: UnsafePointer<CChar>?, legacy: LegacyEncoding) -> String? {
        if let utf8 {
            return String(cString: utf8)
        }
        guard let raw else { return nil }
        let bytes = Data(bytes: raw, count: strlen(raw))
        if let text = String(data: bytes, encoding: .utf8) {
            return text
        }
        return String(data: bytes, encoding: legacy.stringEncoding)
    }

    /// The path components of an entry name, or `nil` if the entry must not be shown.
    ///
    /// `./` and empty components are dropped. Names that could escape the archive's root when
    /// extracted (`../x`, `/etc/x`, `C:\x`) are rejected: an archive is untrusted input, and an
    /// entry like that only exists to write somewhere it shouldn't.
    static func components(of name: String) -> [String]? {
        let unified = name.replacingOccurrences(of: "\\", with: "/")
        if unified.hasPrefix("/") || unified.hasPrefix("~") || unified.dropFirst().hasPrefix(":") {
            return nil
        }
        var result: [String] = []
        for part in unified.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".": continue
            case "..": return nil
            default: result.append(String(part))
            }
        }
        if result.contains(where: { $0.contains("\0") }) {
            return nil
        }
        return result
    }
}
