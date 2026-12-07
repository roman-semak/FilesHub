import Foundation

/// The parts of GitHub's "latest release" JSON that the update check needs.
///
/// GitHub sends many more fields; `Decodable` ignores the ones not listed here.
public struct GitHubRelease: Sendable, Equatable, Decodable {
    /// The git tag, e.g. `v1.2.0`.
    public let tagName: String
    /// The release title; may be empty.
    public let name: String?
    /// The release notes in Markdown; may be empty.
    public let body: String?
    /// The release's page on github.com.
    public let htmlURL: URL
    /// Whether the release is marked as a pre-release.
    public let prerelease: Bool
    /// Whether the release is an unpublished draft.
    public let draft: Bool

    /// The JSON uses snake_case; CodingKeys maps it to Swift's camelCase names.
    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case prerelease
        case draft
    }

    /// Creates a release (used by tests).
    public init(
        tagName: String, name: String? = nil, body: String? = nil, htmlURL: URL,
        prerelease: Bool = false, draft: Bool = false
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.prerelease = prerelease
        self.draft = draft
    }

    /// The first `limit` characters of the notes, cut at a word boundary, with `…` when shortened.
    /// Empty when the release has no notes.
    public func notesExcerpt(limit: Int = 500) -> String {
        let text = (body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > limit else { return text }
        let cut = String(text.prefix(limit))
        let atWord = cut.lastIndex(where: \.isWhitespace).map { String(cut[..<$0]) } ?? cut
        return atWord.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
