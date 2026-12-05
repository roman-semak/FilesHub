/// How Drive names become unique path components.
///
/// Drive allows several items with the same name in one folder; a path can't. A listing shows them
/// all: the first keeps its name, the next ones get a number before the extension
/// (`report.txt`, `report (2).txt`, `report (3).txt`). The order is Drive's `name,createdTime`
/// ordering, so the oldest item keeps the plain name and the numbers are the same every time.
///
/// A number is never one that is already taken in the folder: if a real `report (2).txt` was
/// listed before, the duplicate becomes `report (3).txt`. Whether an item shares its name with
/// another one can be asked with ``GoogleDriveProvider/isDuplicate(_:)``; the UI uses it to show
/// a warning badge, and writes onto such names are refused.
public enum GoogleDriveNames {
    /// `name` with ` (number)` before its extension: `a.txt` → `a (2).txt`, `notes` → `notes (2)`,
    /// `.env` → `.env (2)` (a leading dot is not an extension).
    public static func numbered(_ name: String, _ number: Int) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else {
            return "\(name) (\(number))"
        }
        return "\(name[..<dot]) (\(number))\(name[dot...])"
    }

    /// The name a Drive item is shown with before duplicates are numbered: `/` (allowed in Drive,
    /// not in paths) becomes the full-width `／`, and Workspace files get their export extension.
    static func shownName(_ stored: String, export: GoogleDriveExport?) -> String {
        let safe = stored.replacingOccurrences(of: "/", with: "／")
        return export.map { "\(safe).\($0.fileExtension)" } ?? safe
    }
}

/// Gives each item of one listing a unique name, in listing order (see ``GoogleDriveNames``).
struct DriveNamer {
    private var taken: Set<String> = []
    private var nextNumber: [String: Int] = [:]

    /// The unique name for an item shown as `name`.
    mutating func assign(_ name: String) -> String {
        guard taken.contains(name) else {
            taken.insert(name)
            return name
        }
        var number = nextNumber[name] ?? 2
        var candidate = GoogleDriveNames.numbered(name, number)
        while taken.contains(candidate) {
            number += 1
            candidate = GoogleDriveNames.numbered(name, number)
        }
        nextNumber[name] = number + 1
        taken.insert(candidate)
        return candidate
    }
}
