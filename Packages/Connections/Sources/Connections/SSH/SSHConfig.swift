import Foundation

/// Settings resolved from `~/.ssh/config` for one host alias.
public struct SSHHostConfig: Sendable, Hashable {
    /// Real host to connect to (`HostName`), or the alias itself.
    public var hostName: String
    /// `User`, if set.
    public var user: String?
    /// `Port`, if set.
    public var port: Int?
    /// `IdentityFile` entries, expanded, in order.
    public var identityFiles: [String]
    /// `IdentitiesOnly yes`.
    public var identitiesOnly: Bool
}

/// A parsed subset of OpenSSH client config: `Host`, `HostName`, `User`, `Port`, `IdentityFile`,
/// `IdentitiesOnly` and `Include`. Other keywords are ignored; `Match` blocks are skipped
/// (they need runtime checks we don't do), so their settings never apply.
///
/// Like OpenSSH, the first value found for a keyword wins; `IdentityFile` accumulates.
public struct SSHConfig: Sendable {
    struct Block: Sendable {
        /// `nil` = settings before any `Host` line (apply to every host).
        var patterns: [String]?
        var settings: [(keyword: String, value: String)] = []
    }

    var blocks: [Block]

    /// Environment used to expand `~` and `%` tokens.
    public struct Environment: Sendable {
        /// Home folder, without a trailing slash.
        public var home: String
        /// Local user name.
        public var localUser: String

        /// Creates an environment.
        public init(home: String, localUser: String) {
            self.home = home
            self.localUser = localUser
        }

        /// The current user's.
        public static var current: Environment {
            Environment(home: NSHomeDirectory(), localUser: NSUserName())
        }
    }

    /// Parses config text. `include` returns the texts of the files an `Include` argument names
    /// (it does the globbing and path resolution); it's called at most 16 levels deep.
    public init(text: String, include: (String) -> [String] = { _ in [] }) {
        var blocks = [Block(patterns: nil)]
        Self.parse(text, into: &blocks, include: include, depth: 0)
        self.blocks = blocks
    }

    /// Loads `~/.ssh/config` (and its `Include`s). A missing file gives an empty config.
    public static func load(environment: Environment = .current) -> SSHConfig {
        let sshFolder = URL(filePath: environment.home).appending(path: ".ssh", directoryHint: .isDirectory)
        let text = (try? String(contentsOf: sshFolder.appending(path: "config"), encoding: .utf8)) ?? ""
        return SSHConfig(text: text) { argument in
            Self.includedFiles(argument, sshFolder: sshFolder, environment: environment)
                .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
    }

    /// Settings for `alias` (what the user typed as host).
    public func resolve(_ alias: String, environment: Environment = .current) -> SSHHostConfig {
        var values: [String: String] = [:]
        var identities: [String] = []
        for block in blocks where block.patterns.map({ HostPattern.matches(alias, list: $0) }) ?? true {
            for (keyword, value) in block.settings {
                if keyword == "identityfile" {
                    identities.append(value)
                } else if values[keyword] == nil {
                    values[keyword] = value
                }
            }
        }
        let hostName = values["hostname"].map { Self.expand($0, host: alias, user: nil, environment) } ?? alias
        let user = values["user"]
        return SSHHostConfig(
            hostName: hostName,
            user: user,
            port: values["port"].flatMap(Int.init),
            identityFiles: identities.map { Self.expand($0, host: hostName, user: user, environment) },
            identitiesOnly: values["identitiesonly"]?.lowercased() == "yes"
        )
    }

    // MARK: - Parsing

    private static let known: Set = [
        "host",
        "match",
        "hostname",
        "user",
        "port",
        "identityfile",
        "identitiesonly",
        "include",
    ]

    private static func parse(_ text: String, into blocks: inout [Block], include: (String) -> [String], depth: Int) {
        for line in text.split(whereSeparator: \.isNewline) {
            let words = tokens(String(line))
            guard let first = words.first else { continue }
            let keyword = first.lowercased()
            let arguments = Array(words.dropFirst())
            guard known.contains(keyword), !arguments.isEmpty else { continue }
            switch keyword {
            case "host":
                blocks.append(Block(patterns: arguments))
            case "match":
                // An empty pattern list never matches, so the block's settings are ignored.
                blocks.append(Block(patterns: []))
            case "include":
                guard depth < 16 else { continue }
                for argument in arguments {
                    for included in include(argument) {
                        parse(included, into: &blocks, include: include, depth: depth + 1)
                    }
                }
            default:
                blocks[blocks.count - 1].settings.append((keyword, arguments[0]))
            }
        }
    }

    /// Splits a line into words: whitespace or one `=` separates keyword and value,
    /// double quotes group, `#` starts a comment.
    static func tokens(_ line: String) -> [String] {
        var words: [String] = []
        var current = ""
        var inQuotes = false
        var hasWord = false
        for character in line {
            if character == "\"" {
                inQuotes.toggle()
                hasWord = true
            } else if !inQuotes, character == "#" {
                break
            } else if !inQuotes, character.isWhitespace || (character == "=" && words.isEmpty) {
                if hasWord {
                    words.append(current)
                }
                current = ""
                hasWord = false
            } else {
                current.append(character)
                hasWord = true
            }
        }
        if hasWord {
            words.append(current)
        }
        return words
    }

    /// Expands `~` and the `%d %u %h %r %%` tokens, as OpenSSH does for paths in its config.
    public static func expand(_ value: String, host: String, user: String?, _ environment: Environment) -> String {
        var text = value
        if text == "~" || text.hasPrefix("~/") {
            text = environment.home + text.dropFirst()
        }
        guard text.contains("%") else { return text }
        var result = ""
        var iterator = text.makeIterator()
        while let character = iterator.next() {
            guard character == "%", let token = iterator.next() else {
                result.append(character)
                continue
            }
            switch token {
            case "d": result += environment.home
            case "u": result += environment.localUser
            case "h": result += host
            case "r": result += user ?? environment.localUser
            case "%": result += "%"
            default: result += "%\(token)"
            }
        }
        return result
    }

    private static func includedFiles(_ argument: String, sshFolder: URL, environment: Environment) -> [URL] {
        let expanded = expand(argument, host: "", user: nil, environment)
        // Relative includes are relative to ~/.ssh, like OpenSSH's user config.
        let path = expanded.hasPrefix("/") ? expanded : sshFolder.appending(path: expanded).path
        let folder = (path as NSString).deletingLastPathComponent
        let namePattern = (path as NSString).lastPathComponent
        guard namePattern.contains("*") || namePattern.contains("?") else { return [URL(filePath: path)] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { HostPattern.matches($0, list: [namePattern]) }.sorted()
            .map { URL(filePath: folder).appending(path: $0) }
    }
}
