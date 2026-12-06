import Foundation

/// Parses `git status --porcelain=v2 -z --branch`.
///
/// With `-z` every record ends with a NUL byte and paths are never quoted, so names with spaces,
/// quotes, newlines or non-ASCII characters come through unchanged. A rename record is followed by
/// a second record holding the original path. Record formats (from `git help status`):
///
///     # branch.oid <commit> | (initial)
///     # branch.head <branch> | (detached)
///     # branch.upstream <upstream>
///     # branch.ab +<ahead> -<behind>
///     1 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <path>
///     2 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <X><score> <path>\0<origPath>
///     u <XY> <sub> <m1> <m2> <m3> <mW> <h1> <h2> <h3> <path>
///     ? <path>
///     ! <path>
///
/// Unknown record types and headers are skipped, so newer Git versions keep working.
public enum GitPorcelainParser {
    /// Parses the raw output.
    /// - Throws: ``GitError/malformedOutput(record:)`` when a known record has too few fields.
    public static func parse(_ output: Data) throws(GitError) -> GitStatusReport {
        var report = GitStatusReport()
        // Splitting bytes, not a decoded string: a NUL can't occur inside a UTF-8 character.
        var records = output.split(separator: 0, omittingEmptySubsequences: true)
            .map { String(bytes: $0, encoding: .utf8) ?? "" }[...] // APFS names are always valid UTF-8
        while let record = records.popFirst() {
            switch record.first {
            case "#":
                parseHeader(record, into: &report.branch)
            case "1":
                let fields = try split(record, fieldsBeforePath: 8)
                report.entries.append(GitStatusEntry(path: fields.path, status: ordinaryStatus(fields.code)))
            case "2":
                let fields = try split(record, fieldsBeforePath: 9)
                guard let original = records.popFirst() else { throw .malformedOutput(record: record) }
                report.entries.append(GitStatusEntry(
                    path: fields.path, status: renameStatus(fields.code), originalPath: original
                ))
            case "u":
                let fields = try split(record, fieldsBeforePath: 10)
                report.entries.append(GitStatusEntry(path: fields.path, status: .conflicted))
            case "?", "!":
                guard record.count > 2 else { throw .malformedOutput(record: record) }
                let raw = String(record.dropFirst(2))
                let isDirectory = raw.hasSuffix("/")
                report.entries.append(GitStatusEntry(
                    path: isDirectory ? String(raw.dropLast()) : raw,
                    status: record.first == "?" ? .untracked : .ignored,
                    isDirectory: isDirectory
                ))
            default:
                continue
            }
        }
        return report
    }

    /// Splits off the fixed fields; the rest of the record is the path (which may contain spaces).
    private static func split(
        _ record: String,
        fieldsBeforePath count: Int
    ) throws(GitError) -> (code: String, path: String) {
        let parts = record.split(separator: " ", maxSplits: count, omittingEmptySubsequences: false)
        guard parts.count == count + 1, parts[1].count == 2, !parts[count].isEmpty else {
            throw .malformedOutput(record: record)
        }
        return (String(parts[1]), String(parts[count]))
    }

    /// The `XY` code of an ordinary record: X is the index, Y the working tree, `.` means unchanged.
    static func ordinaryStatus(_ code: String) -> GitFileStatus {
        let index = code.first
        let tree = code.last
        if index == "D" || tree == "D" {
            return .deleted
        }
        switch index {
        case "A", "C": return .added
        case "R": return .renamed
        default: return .modified
        }
    }

    /// The `XY` code of a rename or copy record.
    static func renameStatus(_ code: String) -> GitFileStatus {
        if code.last == "D" {
            return .deleted
        }
        return code.first == "C" ? .added : .renamed
    }

    private static func parseHeader(_ record: String, into branch: inout GitBranchStatus) {
        let parts = record.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "#" else { return }
        let value = String(parts[2])
        switch parts[1] {
        case "branch.oid": branch.commit = value == "(initial)" ? nil : value
        case "branch.head": branch.head = value == "(detached)" ? nil : value
        case "branch.upstream": branch.upstream = value
        case "branch.ab":
            for count in value.split(separator: " ") {
                if count.hasPrefix("+") {
                    branch.ahead = Int(count.dropFirst()) ?? 0
                } else if count.hasPrefix("-") {
                    branch.behind = Int(count.dropFirst()) ?? 0
                }
            }
        default: break
        }
    }
}
