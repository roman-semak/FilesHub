/// Everything the Batch Rename sheet lets the user set. Applied in this order (as in Total
/// Commander): the patterns build the new name, then find & replace, then the case change.
public struct RenameRules: Sendable, Equatable {
    /// Template for the part before the extension (see ``RenamePattern``).
    public var namePattern: String
    /// Template for the extension, without the dot. Empty gives a name without extension.
    public var extensionPattern: String
    /// Find & replace, after the patterns.
    public var replacement: TextReplacement
    /// Case change, last.
    public var caseChange: CaseChange
    /// Which part find & replace and the case change work on.
    public var scope: RenameScope
    /// Defaults of `[C]`.
    public var counter: CounterSettings

    /// Creates rules. The defaults keep every name as it is.
    public init(
        namePattern: String = "[N]",
        extensionPattern: String = "[E]",
        replacement: TextReplacement = TextReplacement(),
        caseChange: CaseChange = .unchanged,
        scope: RenameScope = .name,
        counter: CounterSettings = CounterSettings()
    ) {
        self.namePattern = namePattern
        self.extensionPattern = extensionPattern
        self.replacement = replacement
        self.caseChange = caseChange
        self.scope = scope
        self.counter = counter
    }
}

/// The part of the name find & replace and the case change apply to.
public enum RenameScope: String, Sendable, CaseIterable {
    /// The name without extension.
    case name
    /// The extension only.
    case ext
    /// The whole name. Find & replace sees `name.ext` as one string, so a pattern may cross the dot.
    case both
}

/// Settings of the `[C]` counter. Item *i* (0-based, in the order shown) gets `start + i × step`.
public struct CounterSettings: Sendable, Equatable {
    /// The most digits a counter may be padded to.
    public static let maxWidth = 10

    /// First value.
    public var start: Int
    /// Increment per item (may be negative).
    public var step: Int
    /// Minimum digits, padded with zeros: width 3 gives `007`.
    public var width: Int

    /// Creates settings; by default 1, 2, 3…
    public init(start: Int = 1, step: Int = 1, width: Int = 1) {
        self.start = start
        self.step = step
        self.width = width
    }

    /// The counter text for item `index`, with `override` (from `[C:…]`) taking precedence.
    func text(for index: Int, override: CounterOverride) -> String {
        let value = (override.start ?? start) + index * (override.step ?? step)
        let width = min(Self.maxWidth, max(0, override.width ?? width))
        let digits = String(value.magnitude)
        let padded = String(repeating: "0", count: max(0, width - digits.count)) + digits
        return value < 0 ? "-" + padded : padded
    }
}

/// Find & replace on the new name.
public struct TextReplacement: Sendable, Equatable {
    /// How `find` is read.
    public enum Mode: String, Sendable, CaseIterable {
        /// Plain text.
        case plain
        /// An ICU regular expression; `replace` may use `$1`, `$2`… for capture groups.
        case regex
    }

    /// What to look for. Empty turns find & replace off.
    public var find: String
    /// What to put in its place. Every occurrence is replaced.
    public var replace: String
    /// Plain text or regular expression.
    public var mode: Mode
    /// Match upper and lower case exactly.
    public var caseSensitive: Bool

    /// Creates a replacement; off by default.
    public init(find: String = "", replace: String = "", mode: Mode = .plain, caseSensitive: Bool = false) {
        self.find = find
        self.replace = replace
        self.mode = mode
        self.caseSensitive = caseSensitive
    }
}
