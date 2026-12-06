/// A parsed name or extension template, Total Commander "Multi-Rename" style.
///
/// | Token | Meaning |
/// |---|---|
/// | `[N]` | name without extension; `[N2-5]` characters 2…5, `[N3]` one character, `[N2-]` from 2 on, `[N-3-]` the last three, `[N2,4]` four characters from 2 (1-based) |
/// | `[E]` | extension, with the same ranges as `[N]` |
/// | `[C]` | counter with the sheet's start, step and digits; `[C:10:5:3]` sets start 10, step 5, 3 digits for this token (empty fields keep the sheet's value: `[C::2]`) |
/// | `[D]` | modification date, `yyyy-MM-dd` |
/// | `[T]` | modification time, `HH.mm.ss` (a colon is not allowed in names on macOS) |
/// | `[P]` | name of the parent folder |
/// | `[[` | a literal `[` |
///
/// Everything else is literal text. Token letters may be lower case.
public struct RenamePattern: Sendable, Equatable {
    /// The pieces of the template, in order.
    public let tokens: [RenameToken]

    /// Parses `template`. Throws ``BatchRenameError`` on an unknown token or an unclosed `[`.
    public init(_ template: String) throws(BatchRenameError) {
        var tokens: [RenameToken] = []
        var literal = ""
        var rest = Substring(template)
        while let char = rest.first {
            rest = rest.dropFirst()
            guard char == "[" else {
                literal.append(char)
                continue
            }
            if rest.first == "[" {
                literal.append("[")
                rest = rest.dropFirst()
                continue
            }
            guard let close = rest.firstIndex(of: "]") else { throw .unclosedBracket }
            if !literal.isEmpty {
                tokens.append(.text(literal))
                literal = ""
            }
            try tokens.append(RenameToken(body: String(rest[..<close])))
            rest = rest[rest.index(after: close)...]
        }
        if !literal.isEmpty {
            tokens.append(.text(literal))
        }
        self.tokens = tokens
    }
}
