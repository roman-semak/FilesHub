import Core
import Foundation

/// One entry of an FTP directory listing.
struct FTPListingEntry: Equatable, Sendable {
    var name: String
    var kind: FileKind
    var size: Int64?
    var modified: Date?
    var permissions: UInt16?
    var symlinkTarget: String?
}

/// Parses FTP listings. `MLSD` (RFC 3659) is machine-readable; `LIST` output isn't standardised,
/// so we recognise the two formats nearly every server uses: Unix `ls -l` and DOS/IIS.
/// Lines we can't parse are skipped, not guessed at.
enum FTPListingParser {
    // MARK: MLSD / MLST

    /// Parses `MLSD` output (one `fact=value;… name` per line). Skips `.`/`..` entries.
    static func parseMLSD(_ text: String) -> [FTPListingEntry] {
        text.split(whereSeparator: \.isNewline).compactMap { parseMLSxLine(String($0)) }
    }

    /// Parses one `MLSD` line or the fact line of an `MLST` reply (which starts with a space).
    static func parseMLSxLine(_ rawLine: String) -> FTPListingEntry? {
        let line = rawLine.hasPrefix(" ") ? String(rawLine.dropFirst()) : rawLine
        // Facts end at the first "; " (or a leading space when there are no facts).
        guard let separator = line.range(of: " ") else { return nil }
        let factsPart = line[..<separator.lowerBound]
        let name = String(line[separator.upperBound...])
        guard !name.isEmpty, !name.contains("/") || name.hasPrefix("/") else { return nil }
        var facts: [String: String] = [:]
        for fact in factsPart.split(separator: ";") {
            let pair = fact.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            facts[pair[0].lowercased()] = String(pair[1])
        }
        let type = facts["type"]?.lowercased() ?? "file"
        let kind: FileKind
        switch type {
        case "cdir", "pdir": return nil
        case "dir": kind = .directory
        case "file": kind = .file
        default: kind = type.contains("slink") ? .symlink : .other
        }
        return FTPListingEntry(
            name: name.hasPrefix("/") ? (name as NSString).lastPathComponent : name,
            kind: kind,
            size: kind == .file ? facts["size"].flatMap { Int64($0) } : nil,
            modified: facts["modify"].flatMap(parseMLSxTime),
            permissions: facts["unix.mode"].flatMap { UInt16($0, radix: 8) }.map { $0 & 0o7777 }
        )
    }

    /// `YYYYMMDDHHMMSS[.sss]`, always UTC.
    static func parseMLSxTime(_ value: String) -> Date? {
        let digits = value.prefix(14)
        guard digits.count == 14, digits.allSatisfy(\.isNumber) else { return nil }
        func number(_ start: Int, _ length: Int) -> Int? {
            let from = digits.index(digits.startIndex, offsetBy: start)
            return Int(digits[from ..< digits.index(from, offsetBy: length)])
        }
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(identifier: "UTC")
        components.year = number(0, 4)
        components.month = number(4, 2)
        components.day = number(6, 2)
        components.hour = number(8, 2)
        components.minute = number(10, 2)
        components.second = number(12, 2)
        return components.date
    }

    // MARK: LIST

    /// Parses `LIST` output in Unix or DOS format. `now` decides the year of Unix dates that
    /// show a time instead of a year ("within the last six months").
    static func parseLIST(_ text: String, now: Date = Date()) -> [FTPListingEntry] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let line = String(line)
            let entry = parseUnixLine(line, now: now) ?? parseDOSLine(line)
            guard let entry, entry.name != ".", entry.name != "..", !entry.name.contains("/") else { return nil }
            return entry
        }
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    static func parseUnixLine(_ line: String, now: Date) -> FTPListingEntry? {
        // `drwxr-xr-x  2 owner group  4096 Dec  5 14:57 name` (links/owner/group vary between servers).
        // A regex literal is checked at compile time; it's local because `Regex` isn't `Sendable`.
        // swiftlint:disable:next line_length
        let unixLine = #/^([\-dlbcps])[rwxsStTlL\-]{9}[+@.]?\s+(?:.*?\s+)?(\d+)\s+([A-Za-z]{3})\s+(\d{1,2})\s+(\d{1,2}:\d{2}|\d{4})\s(.*)$/#
        guard let match = line.wholeMatch(of: unixLine),
              let month = months.firstIndex(of: match.3.lowercased()).map({ $0 + 1 }),
              let day = Int(match.4)
        else { return nil }
        var name = String(match.6)
        // Some servers put two spaces before the name when the time column is short.
        if name.hasPrefix(" "), !name.trimmingCharacters(in: .whitespaces).isEmpty {
            name = String(name.drop(while: { $0 == " " }))
        }
        var target: String?
        let kind: FileKind = switch match.1 {
        case "d": .directory
        case "-": .file
        case "l": .symlink
        default: .other
        }
        if kind == .symlink, let arrow = name.range(of: " -> ") {
            target = String(name[arrow.upperBound...])
            name = String(name[..<arrow.lowerBound])
        }
        return FTPListingEntry(
            name: name,
            kind: kind,
            size: kind == .file ? Int64(match.2) : nil,
            modified: unixDate(month: month, day: day, yearOrTime: String(match.5), now: now),
            permissions: unixPermissions(line),
            symlinkTarget: target
        )
    }

    private static func unixDate(month: Int, day: Int, yearOrTime: String, now: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        var components = DateComponents(month: month, day: day)
        if yearOrTime.contains(":") {
            let parts = yearOrTime.split(separator: ":")
            components.hour = Int(parts[0])
            components.minute = Int(parts[1])
            // `ls` shows a time for dates within the last ~6 months: take this year unless that
            // puts the date in the future, then it was last year.
            let year = calendar.component(.year, from: now)
            components.year = year
            if let date = calendar.date(from: components), date > now.addingTimeInterval(86400) {
                components.year = year - 1
            }
        } else {
            components.year = Int(yearOrTime)
        }
        return calendar.date(from: components)
    }

    private static func unixPermissions(_ line: String) -> UInt16? {
        let bits = Array(line.dropFirst().prefix(9))
        guard bits.count == 9 else { return nil }
        var mode: UInt16 = 0
        for (index, character) in bits.enumerated() where character != "-" && character != "S" && character != "T" {
            mode |= 1 << UInt16(8 - index)
        }
        return mode
    }

    static func parseDOSLine(_ line: String) -> FTPListingEntry? {
        // `12-05-26  02:57PM       <DIR>          name` or `12-05-2026  14:57   1054 name`.
        let dosLine = #/^(\d{2})-(\d{2})-(\d{2}|\d{4})\s+(\d{1,2}):(\d{2})\s*([AaPp][Mm])?\s+(<DIR>|\d+)\s+(.+)$/#
        guard let match = line.wholeMatch(of: dosLine),
              let month = Int(match.1), let day = Int(match.2), var year = Int(match.3),
              var hour = Int(match.4), let minute = Int(match.5)
        else { return nil }
        if year < 100 {
            year += year < 70 ? 2000 : 1900
        }
        if let meridiem = match.6?.lowercased() {
            hour %= 12
            if meridiem == "pm" {
                hour += 12
            }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let isDirectory = match.7 == "<DIR>"
        return FTPListingEntry(
            name: String(match.8),
            kind: isDirectory ? .directory : .file,
            size: isDirectory ? nil : Int64(match.7),
            modified: calendar.date(from: DateComponents(
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute
            ))
        )
    }
}
