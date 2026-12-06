import Foundation

/// How two files with the same name are judged equal.
public enum CompareMode: String, CaseIterable, Sendable, Hashable {
    /// Same size and modification dates within ``CompareOptions/dateTolerance``. Fast: no file is read.
    case sizeAndDate
    /// Same bytes. Both files are read side by side in chunks; nothing is loaded whole.
    case content
    /// Present on both sides with the same kind. Nothing else is checked.
    case nameOnly
}

/// What a folder compare looks at.
public struct CompareOptions: Sendable, Hashable {
    /// How files are compared.
    public var mode: CompareMode
    /// Dates closer than this count as equal. FAT stores 2-second steps, FTP `LIST` often has
    /// minutes only, and S3 keeps upload times, so a few seconds of slack avoids false differences.
    public var dateTolerance: TimeInterval
    /// Compare dotfiles and entries with the hidden flag too.
    public var includeHidden: Bool
    /// Glob patterns (`*`, `?`, `[a-z]`) of entries to leave out, e.g. `*.tmp`, `node_modules`.
    /// A pattern without `/` matches the name; one with `/` matches the path from the compared root.
    public var excludePatterns: [String]

    /// Creates options. By default: size and date with a 2-second tolerance, hidden entries skipped.
    ///
    /// Symbolic links are never followed (no loops, no surprises across volumes): two links are
    /// equal when they point to the same target string.
    public init(
        mode: CompareMode = .sizeAndDate,
        dateTolerance: TimeInterval = 2,
        includeHidden: Bool = false,
        excludePatterns: [String] = []
    ) {
        self.mode = mode
        self.dateTolerance = max(0, dateTolerance)
        self.includeHidden = includeHidden
        self.excludePatterns = excludePatterns
    }

    /// Splits user input like `*.tmp; .git, node_modules` into patterns.
    public static func patterns(from text: String) -> [String] {
        text.split(whereSeparator: { $0 == ";" || $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// `true` if an entry at `path` must be left out of the compare.
    func excludes(_ path: RelativePath, isHidden: Bool) -> Bool {
        if isHidden, !includeHidden {
            return true
        }
        return excludePatterns.contains { pattern in
            let subject = pattern.contains("/") ? path.description : path.name
            // fnmatch is the POSIX glob matcher; 0 means "matches".
            return fnmatch(pattern, subject, 0) == 0
        }
    }
}
