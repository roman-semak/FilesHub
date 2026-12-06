import Foundation

/// One rule of a language: a regular expression and the kind of token it finds.
/// Patterns must not contain capturing groups (use `(?:…)`): the highlighter joins all rules of a
/// language into one alternation and tells them apart by group number.
struct SyntaxRule {
    let kind: SyntaxTokenKind
    let pattern: String

    init(_ kind: SyntaxTokenKind, _ pattern: String) {
        self.kind = kind
        self.pattern = pattern
    }
}

/// The rules per language, in priority order: at any position the earliest-starting match wins,
/// and among matches starting at the same place the first rule does. So comments and strings come
/// first, and a `//` inside a string stays part of the string.
enum SyntaxRules {
    static let lineComment = SyntaxRule(.comment, #"//[^\n]*"#)
    static let blockComment = SyntaxRule(.comment, #"/\*[\s\S]*?(?:\*/|\z)"#)
    static let hashComment = SyntaxRule(.comment, #"(?<![\w$"'])#[^\n]*"#)
    static let doubleQuoted = SyntaxRule(.string, #""(?:[^"\\\n]|\\.)*"?"#)
    static let singleQuoted = SyntaxRule(.string, #"'(?:[^'\\\n]|\\.)*'?"#)
    static let number = SyntaxRule(
        .number, #"\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?)\b"#
    )

    static func keywords(_ words: String, kind: SyntaxTokenKind = .keyword) -> SyntaxRule {
        let list = words.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
        return SyntaxRule(kind, #"\b(?:"# + list.joined(separator: "|") + #")\b"#)
    }

    static func rules(for language: SyntaxLanguage) -> [SyntaxRule] {
        switch language {
        case .swift: swift
        case .json: json
        case .javascript: javascript
        case .python: python
        case .shell: shell
        case .markdown: markdown
        case .yaml: yaml
        case .html: html
        case .css: css
        case .cFamily: cFamily
        }
    }

    static let swift: [SyntaxRule] = [
        lineComment, blockComment,
        SyntaxRule(.string, #""""[\s\S]*?(?:"""|\z)"#),
        doubleQuoted,
        SyntaxRule(.keyword, #"[@#][A-Za-z_]\w*"#),
        keywords("""
        actor any as associatedtype async await break case catch class continue default defer deinit \
        do else enum extension fallthrough false fileprivate final for func guard if import in indirect \
        init inout internal is lazy let mutating nil nonisolated open operator override private protocol \
        public repeat rethrows return self Self some static struct subscript super switch throw throws \
        true try typealias var weak where while consuming borrowing sending package
        """),
        number,
    ]

    static let json: [SyntaxRule] = [
        SyntaxRule(.attribute, #""(?:[^"\\\n]|\\.)*"(?=\s*:)"#),
        doubleQuoted,
        keywords("true false null", kind: .number),
        SyntaxRule(.number, #"-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#),
    ]

    static let javascript: [SyntaxRule] = [
        lineComment, blockComment,
        SyntaxRule(.string, #"`(?:[^`\\]|\\[\s\S])*(?:`|\z)"#),
        doubleQuoted, singleQuoted,
        SyntaxRule(.keyword, #"@[A-Za-z_]\w*"#),
        keywords("""
        abstract as async await break case catch class const constructor continue debugger declare default \
        delete do else enum export extends false finally for from function get if implements import in \
        instanceof interface let new null of private protected public readonly return set static super \
        switch this throw true try type typeof undefined var void while with yield keyof satisfies
        """),
        number,
    ]

    static let python: [SyntaxRule] = [
        SyntaxRule(.string, #"[rRbBuUfF]{0,2}"""[\s\S]*?(?:"""|\z)"#),
        SyntaxRule(.string, #"[rRbBuUfF]{0,2}'''[\s\S]*?(?:'''|\z)"#),
        hashComment,
        SyntaxRule(.string, #"[rRbBuUfF]{0,2}"(?:[^"\\\n]|\\.)*"?"#),
        SyntaxRule(.string, #"[rRbBuUfF]{0,2}'(?:[^'\\\n]|\\.)*'?"#),
        SyntaxRule(.keyword, #"@[A-Za-z_][\w.]*"#),
        keywords("""
        False None True and as assert async await break class continue def del elif else except finally \
        for from global if import in is lambda match case nonlocal not or pass raise return self try while \
        with yield
        """),
        number,
    ]

    static let shell: [SyntaxRule] = [
        hashComment,
        doubleQuoted,
        SyntaxRule(.string, #"'[^']*'?"#),
        SyntaxRule(.attribute, #"\$(?:\{[^}\n]*\}?|[A-Za-z_]\w*|[0-9#?@*$!-])"#),
        keywords("""
        if then else elif fi case esac for select while until do done in function return local export \
        readonly declare typeset unset shift exit break continue source alias set trap eval exec
        """),
        number,
    ]

    static let markdown: [SyntaxRule] = [
        SyntaxRule(.string, #"```[\s\S]*?(?:```|\z)"#),
        SyntaxRule(.comment, #"<!--[\s\S]*?(?:-->|\z)"#),
        SyntaxRule(.keyword, #"(?m:^#{1,6}[ \t][^\n]*)"#),
        SyntaxRule(.string, #"`[^`\n]+`"#),
        SyntaxRule(.attribute, #"!?\[[^\]\n]*\]\([^)\n]*\)"#),
        SyntaxRule(.number, #"(?m:^[ \t]*(?:[-*+]|\d+\.)(?=[ \t]))"#),
        SyntaxRule(.keyword, #"\*\*[^*\n]+\*\*|__[^_\n]+__"#),
    ]

    static let yaml: [SyntaxRule] = [
        SyntaxRule(.comment, #"(?<![^\s])#[^\n]*"#),
        doubleQuoted, singleQuoted,
        SyntaxRule(.attribute, #"(?m:^[ \t]*(?:-[ \t]+)?[^\s:#'"][^:\n#]*?(?=[ \t]*:(?:[ \t]|$)))"#),
        SyntaxRule(.keyword, #"(?m:^(?:---|\.\.\.)$)|[&*][\w-]+|![\w!/-]+"#),
        keywords("true false yes no on off null", kind: .number),
        SyntaxRule(.number, #"(?<![\w.])-?\d+(?:\.\d+)?(?![\w.])"#),
    ]

    static let html: [SyntaxRule] = [
        SyntaxRule(.comment, #"<!--[\s\S]*?(?:-->|\z)"#),
        SyntaxRule(.keyword, #"<![A-Za-z][^>]*>|<\?[\s\S]*?\?>"#),
        SyntaxRule(.tag, #"</?[A-Za-z][\w:.-]*|/?>"#),
        doubleQuoted, singleQuoted,
        SyntaxRule(.attribute, #"\b[A-Za-z_:][\w:.-]*(?=\s*=)"#),
        SyntaxRule(.number, #"&#?\w+;"#),
    ]

    static let css: [SyntaxRule] = [
        blockComment,
        doubleQuoted, singleQuoted,
        SyntaxRule(.keyword, #"@[\w-]+|!important\b"#),
        SyntaxRule(.attribute, #"(?<![\w-])-{0,2}[A-Za-z][\w-]*(?=\s*:[^:])"#),
        SyntaxRule(.number, #"#[0-9a-fA-F]{3,8}\b|-?\b\d+(?:\.\d+)?(?:%|[a-zA-Z]+)?"#),
    ]

    static let cFamily: [SyntaxRule] = [
        lineComment, blockComment,
        doubleQuoted, singleQuoted,
        SyntaxRule(.keyword, #"(?m:^[ \t]*#[ \t]*[A-Za-z]+)|@[A-Za-z_]\w*"#),
        keywords("""
        auto bool break case catch char class const constexpr continue default delete do double else enum \
        explicit extern false final float for friend goto if inline int long namespace new noexcept nullptr \
        operator override private protected public register return short signed sizeof static struct \
        switch template this throw true try typedef typename union unsigned using virtual void volatile \
        while abstract boolean byte extends implements import instanceof interface native package super \
        synchronized throws transient var val fun when object func go chan defer fallthrough map range \
        select type fn let mut impl trait pub use mod crate self match loop move ref where dyn async await \
        null nil id YES NO
        """),
        number,
    ]
}
