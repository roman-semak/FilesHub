import Foundation

/// Decides whether a name in a `Library` folder belongs to an app. Pure: it only looks at names
/// (``LeftoverScanner`` reads `launchd` property lists itself).
///
/// The rules are deliberately narrow, to avoid removing another app's files:
/// - the bundle id itself, with a known file extension → ``LeftoverMatch/exact``;
/// - a bundle id below it (`com.foo.app.helper`) → ``LeftoverMatch/related``;
/// - `<team id>.<bundle id>` and `group.<bundle id>` group containers → exact; any other group
///   container of the same team (often shared by a vendor's apps) → ``LeftoverMatch/probable``;
/// - the app's name as a whole word, case-insensitive (“Notes” matches `Notes` and `notes-cache`,
///   never `NotesPlus`) → probable. Names that look like another bundle id (`com.other.notes`)
///   are never probable: they name their owner.
public struct LeftoverMatcher: Sendable {
    /// The app being uninstalled.
    public let app: AppBundleInfo

    /// Endings that make `<bundle id><ending>` the app's own item.
    private static let ownEndings = ["", ".plist", ".savedstate", ".binarycookies", ".log", ".sfl", ".sfl2", ".sfl3"]

    /// Creates a matcher for `app`.
    public init(app: AppBundleInfo) {
        self.app = app
    }

    /// How `name` (a direct child of a `kind` folder) matches the app, or `nil`.
    public func match(_ name: String, in kind: LeftoverLocation.Kind) -> LeftoverMatch? {
        let lowered = name.lowercased()
        if kind == .groupContainers, let match = groupContainerMatch(lowered) {
            return match
        }
        if let match = bundleIdentifierMatch(lowered, in: kind) {
            return match
        }
        // A name that is a bundle or group id names its owner: if it isn't this app's id (checked
        // above), it is another app's (`com.other.notes`), whatever words it has.
        if Self.looksLikeIdentifier(name) {
            return nil
        }
        return app.searchNames.contains { Self.containsWord($0, in: name) } ? .probable : nil
    }

    private func bundleIdentifierMatch(_ lowered: String, in kind: LeftoverLocation.Kind) -> LeftoverMatch? {
        let identifier = app.bundleIdentifier.lowercased()
        guard lowered.hasPrefix(identifier) else { return nil }
        let rest = lowered.dropFirst(identifier.count)
        if Self.ownEndings.contains(String(rest)) {
            return .exact
        }
        guard rest.hasPrefix(".") else { return nil } // `com.foo.appx` is another app.
        // ByHost preferences: `<bundle id>.<host UUID>.plist`.
        if kind == .preferencesByHost, rest.hasSuffix(".plist"),
           rest.dropFirst().dropLast(6).allSatisfy({ $0 != "." })
        {
            return .exact
        }
        return .related
    }

    private func groupContainerMatch(_ lowered: String) -> LeftoverMatch? {
        let identifier = app.bundleIdentifier.lowercased()
        var prefixes = ["group."]
        if let team = app.teamIdentifier?.lowercased(), !team.isEmpty {
            prefixes.append(team + ".")
        }
        for prefix in prefixes where lowered.hasPrefix(prefix) {
            let rest = lowered.dropFirst(prefix.count)
            if rest == identifier || rest.hasPrefix(identifier + ".") {
                return .exact
            }
        }
        if let team = app.teamIdentifier?.lowercased(), !team.isEmpty, lowered.hasPrefix(team + ".") {
            return .probable
        }
        return nil
    }

    /// Reverse-DNS style: three or more dot-separated parts and no spaces (`com.foo.bar.plist`).
    static func looksLikeIdentifier(_ name: String) -> Bool {
        !name.contains(" ") && name.split(separator: ".", omittingEmptySubsequences: false).count >= 3
    }

    /// `word` appears in `text` with no letter or digit right before or after it.
    static func containsWord(_ word: String, in text: String) -> Bool {
        guard !word.isEmpty else { return false }
        var searchRange = text.startIndex ..< text.endIndex
        while let found = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange) {
            let before = found.lowerBound > text.startIndex ? text[text.index(before: found.lowerBound)] : nil
            let after = found.upperBound < text.endIndex ? text[found.upperBound] : nil
            if !isWordCharacter(before), !isWordCharacter(after) {
                return true
            }
            searchRange = text.index(after: found.lowerBound) ..< text.endIndex
        }
        return false
    }

    private static func isWordCharacter(_ character: Character?) -> Bool {
        guard let character else { return false }
        return character.isLetter || character.isNumber
    }
}
