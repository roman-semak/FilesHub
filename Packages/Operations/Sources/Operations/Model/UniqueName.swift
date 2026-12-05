/// Finder-style free names for "Keep Both": `a.txt` → `a 2.txt` → `a 3.txt`.
public enum UniqueName {
    /// The first name of the series that `isTaken` rejects.
    ///
    /// - The number goes before the last extension: `photo.jpg` → `photo 2.jpg`.
    ///   Folders and dotfiles have no extension: `.zshrc` → `.zshrc 2`.
    /// - A name that already ends in a number continues the series: `a 2.txt` → `a 3.txt`.
    ///
    /// `isolation` makes it run on the caller's actor (Swift fills it in), so `isTaken` may use that
    /// actor's state without crossing an isolation boundary.
    public static func make(
        for name: String,
        isDirectory: Bool,
        isolation _: isolated (any Actor)? = #isolation,
        isTaken: (String) async throws -> Bool
    ) async rethrows -> String {
        let (stem, ext) = split(name, isDirectory: isDirectory)
        var (base, number) = numbered(stem)
        while true {
            number += 1
            let candidate = "\(base) \(number)\(ext)"
            if try await !isTaken(candidate) {
                return candidate
            }
        }
    }

    /// Splits off the last extension, including its dot. Hidden files without another dot have none.
    static func split(_ name: String, isDirectory: Bool) -> (stem: String, ext: String) {
        guard !isDirectory, let dot = name.lastIndex(of: "."), dot != name.startIndex else {
            return (name, "")
        }
        let ext = name[dot...]
        // "a." or "a. b" aren't extensions.
        guard ext.count > 1, !ext.contains(" ") else { return (name, "") }
        return (String(name[..<dot]), String(ext))
    }

    /// `"a 2"` → `("a", 2)`; `"a"` → `("a", 1)` so the next number is 2.
    static func numbered(_ stem: String) -> (base: String, number: Int) {
        guard let space = stem.lastIndex(of: " "), space != stem.startIndex else { return (stem, 1) }
        let digits = stem[stem.index(after: space)...]
        guard !digits.isEmpty, digits.count < 9, digits.allSatisfy(\.isASCII), let value = Int(digits) else {
            return (stem, 1)
        }
        return (String(stem[..<space]), value)
    }
}
