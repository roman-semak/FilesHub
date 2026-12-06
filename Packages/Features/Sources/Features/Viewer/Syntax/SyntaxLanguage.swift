import Foundation

/// Languages the editor colours. Several file types share one entry where their syntax is close
/// enough for colouring (TypeScript with JavaScript, Java/Go/Rust with C).
public enum SyntaxLanguage: String, CaseIterable, Sendable, Hashable {
    /// Swift.
    case swift
    /// JSON.
    case json
    /// JavaScript and TypeScript.
    case javascript
    /// Python.
    case python
    /// sh, bash, zsh.
    case shell
    /// Markdown.
    case markdown
    /// YAML.
    case yaml
    /// HTML and XML.
    case html
    /// CSS (and SCSS/Less, roughly).
    case css
    /// C, C++, Objective-C, Java, Kotlin, Go, Rust, C#.
    case cFamily

    /// The name shown in the editor's language menu.
    public var displayName: String {
        switch self {
        case .swift: "Swift"
        case .json: "JSON"
        case .javascript: "JavaScript / TypeScript"
        case .python: "Python"
        case .shell: "Shell"
        case .markdown: "Markdown"
        case .yaml: "YAML"
        case .html: "HTML / XML"
        case .css: "CSS"
        case .cFamily: "C / C++ / Java / Go / Rust"
        }
    }

    private static let byExtension: [String: SyntaxLanguage] = [
        "swift": .swift,
        "json": .json, "jsonc": .json, "geojson": .json,
        "js": .javascript, "mjs": .javascript, "cjs": .javascript, "jsx": .javascript,
        "ts": .javascript, "tsx": .javascript, "mts": .javascript, "cts": .javascript,
        "py": .python, "pyw": .python, "pyi": .python,
        "sh": .shell, "bash": .shell, "zsh": .shell, "fish": .shell, "command": .shell,
        "md": .markdown, "markdown": .markdown, "mdown": .markdown,
        "yml": .yaml, "yaml": .yaml,
        "html": .html, "htm": .html, "xhtml": .html, "xml": .html, "plist": .html, "svg": .html,
        "css": .css, "scss": .css, "less": .css,
        "c": .cFamily, "h": .cFamily, "cc": .cFamily, "cpp": .cFamily, "cxx": .cFamily, "hpp": .cFamily,
        "m": .cFamily, "mm": .cFamily, "java": .cFamily, "kt": .cFamily, "kts": .cFamily,
        "go": .cFamily, "rs": .cFamily, "cs": .cFamily, "dart": .cFamily, "scala": .cFamily,
    ]

    private static let byFileName: [String: SyntaxLanguage] = [
        ".bashrc": .shell, ".zshrc": .shell, ".profile": .shell, ".bash_profile": .shell, ".zprofile": .shell,
        "Makefile": .shell, "Dockerfile": .shell, "Podfile": .shell, "Package.resolved": .json,
    ]

    /// The language of a file, from its name or, for scripts without an extension, its `#!` line.
    public static func detect(fileName: String, firstLine: Substring? = nil) -> SyntaxLanguage? {
        if let known = byFileName[fileName] {
            return known
        }
        let ext = (fileName as NSString).pathExtension.lowercased()
        if let known = byExtension[ext] {
            return known
        }
        guard let firstLine, firstLine.hasPrefix("#!") else { return nil }
        if firstLine.contains("python") {
            return .python
        }
        if firstLine.contains("node") || firstLine.contains("deno") {
            return .javascript
        }
        let shells = ["sh", "bash", "zsh", "fish", "ksh"]
        return shells.contains { firstLine.hasSuffix("/\($0)") || firstLine.contains("env \($0)") } ? .shell : nil
    }

    /// Delimiters of tokens that can span lines (block comments, multi-line strings). An edit
    /// near one may change the colours far below it (see ``HighlightPlanner``).
    public var blockDelimiters: [(open: String, close: String)] {
        switch self {
        case .swift: [("/*", "*/"), ("\"\"\"", "\"\"\"")]
        case .javascript: [("/*", "*/"), ("`", "`")]
        case .cFamily, .css: [("/*", "*/")]
        case .python: [("\"\"\"", "\"\"\""), ("'''", "'''")]
        case .html: [("<!--", "-->")]
        case .markdown: [("```", "```"), ("<!--", "-->")]
        case .json, .shell, .yaml: []
        }
    }
}
