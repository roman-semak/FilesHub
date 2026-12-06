import Foundation

/// A text encoding the viewer can detect or the user can pick.
///
/// Only encodings that make sense for files people actually have: Unicode, the two common
/// single-byte fallbacks (Cyrillic Windows-1251 and Western Windows-1252 / Latin-1) and Mac Roman.
public enum TextEncoding: String, CaseIterable, Sendable, Hashable {
    /// UTF-8, the default for almost everything today.
    case utf8
    /// UTF-16, little endian (Windows "Unicode" files).
    case utf16LittleEndian
    /// UTF-16, big endian.
    case utf16BigEndian
    /// Cyrillic Windows code page (old Ukrainian and Russian text files).
    case windows1251
    /// Western Windows code page, a superset of Latin-1 for printable characters.
    case windows1252
    /// ISO 8859-1. Every byte is a character, so decoding never fails.
    case isoLatin1
    /// Classic Mac OS encoding.
    case macRoman

    /// The Foundation encoding.
    public var stringEncoding: String.Encoding {
        switch self {
        case .utf8: .utf8
        case .utf16LittleEndian: .utf16LittleEndian
        case .utf16BigEndian: .utf16BigEndian
        case .windows1251: .windowsCP1251
        case .windows1252: .windowsCP1252
        case .isoLatin1: .isoLatin1
        case .macRoman: .macOSRoman
        }
    }

    /// The byte order mark this encoding can start with, if it has one.
    public var byteOrderMark: [UInt8]? {
        switch self {
        case .utf8: [0xEF, 0xBB, 0xBF]
        case .utf16LittleEndian: [0xFF, 0xFE]
        case .utf16BigEndian: [0xFE, 0xFF]
        default: nil
        }
    }

    /// Bytes per code unit: characters never start at an offset that isn't a multiple of it.
    public var codeUnitSize: Int {
        switch self {
        case .utf16LittleEndian, .utf16BigEndian: 2
        default: 1
        }
    }

    /// The name shown in the encoding menu.
    public var displayName: String {
        switch self {
        case .utf8: "UTF-8"
        case .utf16LittleEndian: "UTF-16 LE"
        case .utf16BigEndian: "UTF-16 BE"
        case .windows1251: String(localized: "Cyrillic (Windows-1251)", bundle: .module)
        case .windows1252: String(localized: "Western (Windows-1252)", bundle: .module)
        case .isoLatin1: String(localized: "Western (ISO Latin 1)", bundle: .module)
        case .macRoman: String(localized: "Western (Mac OS Roman)", bundle: .module)
        }
    }

    /// Decodes `data` (without a BOM). Single-byte encodings fall back to Latin-1 for bytes the
    /// code page leaves undefined (e.g. 0x98 in Windows-1251), so a view never comes up empty.
    public func decode(_ data: Data) -> String? {
        if let text = String(data: data, encoding: stringEncoding) {
            return text
        }
        return codeUnitSize == 1 && self != .utf8 ? String(data: data, encoding: .isoLatin1) : nil
    }

    /// Encodes `text`, or `nil` if a character can't be represented (e.g. "ї" in Windows-1252).
    public func encode(_ text: String) -> Data? {
        text.data(using: stringEncoding, allowLossyConversion: false)
    }
}
