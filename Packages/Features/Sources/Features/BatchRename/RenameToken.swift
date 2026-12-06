/// One piece of a ``RenamePattern``.
public enum RenameToken: Sendable, Equatable {
    /// Literal text.
    case text(String)
    /// `[N…]`: (part of) the name without extension.
    case name(CharacterRange)
    /// `[E…]`: (part of) the extension.
    case ext(CharacterRange)
    /// `[C]` or `[C:start:step:digits]`: the counter. `nil` fields use the sheet's settings.
    case counter(CounterOverride)
    /// `[D]`: modification date.
    case date
    /// `[T]`: modification time.
    case time
    /// `[P]`: parent folder name.
    case parent

    /// Parses the text between `[` and `]`.
    init(body: String) throws(BatchRenameError) {
        let token = "[\(body)]"
        guard let letter = body.first?.uppercased() else { throw .unknownToken(token) }
        let spec = body.dropFirst()
        switch letter {
        case "N": self = try .name(CharacterRange(spec, token: token))
        case "E": self = try .ext(CharacterRange(spec, token: token))
        case "C": self = try .counter(CounterOverride(spec, token: token))
        case "D" where spec.isEmpty: self = .date
        case "T" where spec.isEmpty: self = .time
        case "P" where spec.isEmpty: self = .parent
        default: throw .unknownToken(token)
        }
    }
}

/// A 1-based, inclusive character range of `[N…]` / `[E…]`. Negative positions count from the end
/// (`-1` is the last character). Positions outside the text are clamped, so a range never fails
/// at apply time; it may just give an empty string.
public struct CharacterRange: Sendable, Equatable {
    /// First character; `nil` for the whole text.
    public var start: Int?
    /// Last character; `nil` for "to the end".
    public var end: Int?
    /// A length instead of an end (`[N2,3]`).
    public var length: Int?

    /// The whole text.
    public static let all = CharacterRange()

    /// Creates a range.
    public init(start: Int? = nil, end: Int? = nil, length: Int? = nil) {
        self.start = start
        self.end = end
        self.length = length
    }

    /// `""`, `"3"`, `"2-5"`, `"2-"`, `"-3-"`, `"2,4"`.
    init(_ spec: Substring, token: String) throws(BatchRenameError) {
        guard !spec.isEmpty else {
            self = .all
            return
        }
        var rest = spec
        guard let start = Self.signedInt(&rest), start != 0 else { throw .invalidRange(token) }
        switch rest.first {
        case nil:
            self.init(start: start, end: start)
        case ",":
            rest = rest.dropFirst()
            guard let length = Self.signedInt(&rest), length >= 0, rest.isEmpty else { throw .invalidRange(token) }
            self.init(start: start, length: length)
        case "-":
            rest = rest.dropFirst()
            if rest.isEmpty {
                self.init(start: start)
                return
            }
            guard let end = Self.signedInt(&rest), end != 0, rest.isEmpty else { throw .invalidRange(token) }
            self.init(start: start, end: end)
        default:
            throw .invalidRange(token)
        }
    }

    /// The characters of `text` in this range.
    public func apply(to text: String) -> String {
        guard start != nil else { return text }
        let chars = Array(text)
        let lower = max(0, index(start ?? 1, count: chars.count))
        let upper: Int = if let length {
            lower + length - 1
        } else if let end {
            index(end, count: chars.count)
        } else {
            chars.count - 1
        }
        let clampedUpper = min(chars.count - 1, upper)
        guard lower <= clampedUpper else { return "" }
        return String(chars[lower ... clampedUpper])
    }

    /// 0-based index of a 1-based or negative position.
    private func index(_ position: Int, count: Int) -> Int {
        position > 0 ? position - 1 : count + position
    }

    /// Reads an optionally negative integer from the front of `text`.
    private static func signedInt(_ text: inout Substring) -> Int? {
        let negative = text.first == "-"
        let digits = (negative ? text.dropFirst() : text).prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count < 7, let value = Int(digits) else { return nil }
        text = text.dropFirst((negative ? 1 : 0) + digits.count)
        return negative ? -value : value
    }
}

/// Settings written into a `[C:start:step:digits]` token. `nil` keeps the sheet's value.
public struct CounterOverride: Sendable, Equatable {
    /// First value.
    public var start: Int?
    /// Increment per item.
    public var step: Int?
    /// Minimum digits (zero-padded).
    public var width: Int?

    /// No overrides: `[C]`.
    public init(start: Int? = nil, step: Int? = nil, width: Int? = nil) {
        self.start = start
        self.step = step
        self.width = width
    }

    /// `""` or `":10:5:3"` (fields may be empty).
    init(_ spec: Substring, token: String) throws(BatchRenameError) {
        guard !spec.isEmpty else {
            self.init()
            return
        }
        guard spec.first == ":" else { throw .invalidCounter(token) }
        let fields = spec.dropFirst().split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count <= 3 else { throw .invalidCounter(token) }
        var values: [Int?] = []
        for field in fields {
            if field.isEmpty {
                values.append(nil)
            } else if field.count < 10, let value = Int(field) {
                values.append(value)
            } else {
                throw .invalidCounter(token)
            }
        }
        values += Array(repeating: nil, count: 3 - values.count)
        if let width = values[2], !(0 ... CounterSettings.maxWidth).contains(width) {
            throw .invalidCounter(token)
        }
        self.init(start: values[0], step: values[1], width: values[2])
    }
}
