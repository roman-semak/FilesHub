import Core
import Foundation
import Operations

/// Builds the live preview of a batch rename and flags every problem before anything runs
/// (M5 step B). Pure and synchronous: the sheet calls it on every keystroke.
///
/// Names are compared with ``BatchRename/collisionKey(_:)`` (case- and normalization-insensitive),
/// like the engine. A case-only rename (`a.txt` → `A.txt`) is not a collision with itself.
public struct RenamePlanner: Sendable {
    /// Characters no local (macOS) name may contain. A `:` shows up as `/` in Finder, so it is
    /// refused too.
    public static let localForbiddenCharacters: Set<Character> = ["/", ":", "\u{0}"]
    /// Characters no name may contain on any file system.
    public static let remoteForbiddenCharacters: Set<Character> = ["/", "\u{0}"]
    /// The longest name, in UTF-8 bytes.
    public static let maxNameBytes = 255

    /// The rules to apply.
    public var rules: RenameRules
    /// Characters the target file system refuses.
    public var forbiddenCharacters: Set<Character>
    /// Time zone of `[D]` and `[T]`.
    public var timeZone: TimeZone

    /// Creates a planner.
    public init(
        rules: RenameRules,
        forbiddenCharacters: Set<Character> = RenamePlanner.localForbiddenCharacters,
        timeZone: TimeZone = .current
    ) {
        self.rules = rules
        self.forbiddenCharacters = forbiddenCharacters
        self.timeZone = timeZone
    }

    /// The preview for `items`, in the order given (which drives `[C]`).
    /// - Parameter siblings: everything in the items' folders, hidden items included (the
    ///   items themselves may be in it). Names there that aren't renamed count as taken.
    public func preview(of items: [FileItem], siblings: [FileItem]) -> RenamePreview {
        let formatter: RenameFormatter
        do {
            formatter = try RenameFormatter(rules: rules, timeZone: timeZone)
        } catch {
            let rows = items.map { RenameRow(item: $0, newName: $0.name, issues: [.unchanged]) }
            return RenamePreview(rows: rows, error: error)
        }
        let names = items.enumerated().map { formatter.newName(for: $1, index: $0) }
        var targetCounts: [String: Int] = [:]
        for (item, name) in zip(items, names) {
            targetCounts[Self.key(item, name), default: 0] += 1
        }
        let renamed = Set(items.map(\.path))
        let taken = Set(siblings.filter { !renamed.contains($0.path) }.map { Self.key($0, $0.name) })
        let rows = zip(items, names).map { item, name in
            let key = Self.key(item, name)
            var issues = validate(name)
            if targetCounts[key, default: 0] > 1 {
                issues.append(.duplicate)
            }
            if taken.contains(key) {
                issues.append(.collision)
            }
            if issues.isEmpty, name == item.name {
                issues.append(.unchanged)
            }
            return RenameRow(item: item, newName: name, issues: issues)
        }
        return RenamePreview(rows: rows, error: nil)
    }

    /// Problems of the name on its own.
    private func validate(_ name: String) -> [RenameIssue] {
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            return [.emptyName]
        }
        if name == "." || name == ".." {
            return [.reservedName]
        }
        var issues: [RenameIssue] = []
        let bad = Self.uniqued(name.filter { forbiddenCharacters.contains($0) })
        if !bad.isEmpty {
            issues.append(.invalidCharacters(bad.map { $0 == "\u{0}" ? "NUL" : String($0) }.joined(separator: " ")))
        }
        if name.utf8.count > Self.maxNameBytes {
            issues.append(.tooLong)
        }
        return issues
    }

    /// Folder and collision key of `name` placed next to `item`.
    private static func key(_ item: FileItem, _ name: String) -> String {
        "\(item.path.parent?.string ?? "")\u{0}\(BatchRename.collisionKey(name))"
    }

    private static func uniqued(_ characters: String) -> [Character] {
        var seen: Set<Character> = []
        return characters.filter { seen.insert($0).inserted }
    }
}
