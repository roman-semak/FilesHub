/// A file name split into the part before the extension and the extension (without its dot).
public struct NameParts: Sendable, Equatable {
    /// The name without the extension: `photo` of `photo.jpg`.
    public var stem: String
    /// The extension without its dot: `jpg`. Empty when there is none.
    public var ext: String

    /// Creates parts.
    public init(stem: String, ext: String) {
        self.stem = stem
        self.ext = ext
    }

    /// Splits at the last dot, the way Finder does:
    /// - folders have no extension;
    /// - a leading dot doesn't start one (`.zshrc`);
    /// - `a.` and `a. b` have none either.
    public init(_ name: String, isDirectory: Bool) {
        guard !isDirectory, let dot = name.lastIndex(of: "."), dot != name.startIndex else {
            self.init(stem: name, ext: "")
            return
        }
        let ext = name[name.index(after: dot)...]
        guard !ext.isEmpty, !ext.contains(" ") else {
            self.init(stem: name, ext: "")
            return
        }
        self.init(stem: String(name[..<dot]), ext: String(ext))
    }

    /// The full name: `stem.ext`, or just `stem` without an extension.
    public var joined: String {
        ext.isEmpty ? stem : "\(stem).\(ext)"
    }
}
