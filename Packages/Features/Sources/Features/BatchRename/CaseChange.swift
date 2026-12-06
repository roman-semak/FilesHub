/// A case change applied after find & replace.
public enum CaseChange: String, Sendable, CaseIterable {
    /// Leave the case alone.
    case unchanged
    /// `my file`.
    case lower
    /// `MY FILE`.
    case upper
    /// `My File`: every word starts upper case, the rest is lower case.
    case title
    /// `My file`: only the first letter is upper case, the rest is lower case.
    case firstLetter

    /// `text` with the case changed.
    public func apply(to text: String) -> String {
        switch self {
        case .unchanged: text
        case .lower: text.lowercased()
        case .upper: text.uppercased()
        case .title: Self.capitalize(text, everyWord: true)
        case .firstLetter: Self.capitalize(text, everyWord: false)
        }
    }

    /// Upper-cases the first letter (of every word, or the first letter at all) and lower-cases the rest.
    /// A word starts after anything that is not a letter, digit or apostrophe, so `my_file-name`
    /// becomes `My_File-Name`.
    private static func capitalize(_ text: String, everyWord: Bool) -> String {
        var result = ""
        var atWordStart = true
        var capitalizedOnce = false
        for char in text {
            let isWordChar = char.isLetter || char.isNumber || char == "'" || char == "’"
            if char.isLetter, everyWord ? atWordStart : !capitalizedOnce {
                result += char.uppercased()
                capitalizedOnce = true
            } else {
                result += char.lowercased()
            }
            atWordStart = !isWordChar
        }
        return result
    }
}
