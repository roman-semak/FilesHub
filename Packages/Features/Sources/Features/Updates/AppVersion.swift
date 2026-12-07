import Foundation

/// A semantic version such as `1.10.0`, `v2.0.0-beta.1` or `1.2.3+45`, comparable by SemVer rules.
///
/// - A leading `v`/`V` is ignored, and so is build metadata after `+`.
/// - Missing numeric parts count as zero (`1.2` equals `1.2.0`).
/// - A pre-release (`1.0.0-rc.1`) is older than the same version without a suffix (`1.0.0`).
public struct AppVersion: Sendable, Hashable, Comparable {
    /// Numeric core, without trailing zeros, so that `1.2` and `1.2.0` are the same value (and hash alike).
    private let numbers: [Int]
    /// Dot-separated pre-release identifiers (`["beta", "1"]`); empty for a final release.
    private let preRelease: [String]

    /// Parses a version string. Returns nil when the numeric core is missing or malformed.
    public init?(_ text: String) {
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if let first = rest.first, first == "v" || first == "V" {
            rest = rest.dropFirst()
        }
        // Build metadata never takes part in ordering.
        rest = rest.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let parts = rest.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let core = parts.first, let numbers = Self.parseCore(core) else { return nil }
        let suffix = parts.count > 1 ? parts[1] : ""
        let identifiers = parts.count > 1 ? suffix.split(separator: ".", omittingEmptySubsequences: false)
            .map(String.init) : []
        // "1.0.0-" (a dash with nothing after it) is malformed, not a final release.
        if parts.count > 1, identifiers.contains(where: \.isEmpty) {
            return nil
        }
        self.numbers = Self.trimmingTrailingZeros(numbers)
        preRelease = identifiers
    }

    /// Whether this is a pre-release (alpha, beta, rc…).
    public var isPreRelease: Bool {
        !preRelease.isEmpty
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.numbers != rhs.numbers {
            return lhs.numbers.lexicographicallyPrecedes(rhs.numbers)
        }
        switch (lhs.preRelease.isEmpty, rhs.preRelease.isEmpty) {
        case (true, _): return false // a final release is never older than a pre-release of the same core
        case (false, true): return true
        case (false, false): return comparePreRelease(lhs.preRelease, rhs.preRelease) < 0
        }
    }

    private static func parseCore(_ core: Substring) -> [Int]? {
        let pieces = core.split(separator: ".", omittingEmptySubsequences: false)
        // `Int("+1")` would succeed, so insist on plain ASCII digits.
        let numbers = pieces.compactMap { $0.allSatisfy(\.isASCIIDigit) ? Int($0) : nil }
        return numbers.count == pieces.count ? numbers : nil
    }

    private static func trimmingTrailingZeros(_ numbers: [Int]) -> [Int] {
        var result = numbers
        while result.count > 1, result.last == 0 {
            result.removeLast()
        }
        return result
    }

    /// SemVer rule 11.4: numeric identifiers compare as numbers and sort before alphanumeric ones;
    /// when all shared identifiers are equal, the longer list is greater.
    private static func comparePreRelease(_ lhs: [String], _ rhs: [String]) -> Int {
        for (left, right) in zip(lhs, rhs) where left != right {
            return compareIdentifier(left, right)
        }
        return lhs.count == rhs.count ? 0 : (lhs.count < rhs.count ? -1 : 1)
    }

    private static func compareIdentifier(_ left: String, _ right: String) -> Int {
        switch (Int(left), Int(right)) {
        case let (a?, b?): a < b ? -1 : 1
        case (_?, nil): -1
        case (nil, _?): 1
        case (nil, nil): left < right ? -1 : 1
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}
