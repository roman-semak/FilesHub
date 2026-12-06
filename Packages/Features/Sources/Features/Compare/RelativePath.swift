/// A path inside a compared folder pair, relative to both roots (e.g. `["docs", "a.txt"]`).
///
/// The same relative path names one entry on the left and on the right. The real ``Core/VFSPath``
/// of each side is kept in ``CompareEntry/left`` and ``CompareEntry/right``, because the two sides
/// can spell a name differently (Unicode normalization) and still be matched.
public struct RelativePath: Hashable, Sendable, Comparable, CustomStringConvertible {
    /// Components from the compared root down.
    public let components: [String]

    /// The compared folders themselves.
    public static let root = RelativePath([])

    /// Creates a path from components.
    public init(_ components: [String]) {
        self.components = components
    }

    /// The last component, or an empty string for the root.
    public var name: String {
        components.last ?? ""
    }

    /// Nesting level: 0 for the root, 1 for a direct child.
    public var depth: Int {
        components.count
    }

    /// This path with one more component.
    public func appending(_ name: String) -> RelativePath {
        RelativePath(components + [name])
    }

    /// `a/b/c.txt`, as shown in the UI.
    public var description: String {
        components.joined(separator: "/")
    }

    /// Orders by component, so a folder sorts right before its contents.
    public static func < (lhs: RelativePath, rhs: RelativePath) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }
}
