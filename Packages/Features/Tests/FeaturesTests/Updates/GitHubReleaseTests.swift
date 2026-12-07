import Features
import Foundation
import Testing

struct GitHubReleaseTests {
    static let json = """
    {
      "url": "https://api.github.com/repos/o/r/releases/1",
      "html_url": "https://github.com/o/r/releases/tag/v1.2.0",
      "id": 1,
      "tag_name": "v1.2.0",
      "name": "DualPane 1.2.0",
      "draft": false,
      "prerelease": false,
      "assets": [{"name": "DualPane-1.2.0.dmg"}],
      "body": "- Faster listing\\n- Bug fixes"
    }
    """

    @Test func decodesTheFieldsWeNeedAndIgnoresTheRest() throws {
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(Self.json.utf8))
        #expect(release.tagName == "v1.2.0")
        #expect(release.name == "DualPane 1.2.0")
        #expect(release.htmlURL.absoluteString == "https://github.com/o/r/releases/tag/v1.2.0")
        #expect(release.body == "- Faster listing\n- Bug fixes")
        #expect(!release.prerelease)
        #expect(!release.draft)
    }

    @Test func nullNameAndBodyAreAllowed() throws {
        let text = #"{"tag_name":"v1","name":null,"body":null,"html_url":"https://x.test/r","draft":false,"#
            + #""prerelease":true}"#
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(text.utf8))
        #expect(release.name == nil)
        #expect(release.notesExcerpt().isEmpty)
        #expect(release.prerelease)
    }

    @Test func missingTagFailsToDecode() {
        let text = #"{"html_url":"https://x.test/r","draft":false,"prerelease":false}"#
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(GitHubRelease.self, from: Data(text.utf8))
        }
    }

    @Test func shortNotesAreKeptWhole() throws {
        let release = try GitHubRelease(
            tagName: "v1",
            body: "  Short notes\n",
            htmlURL: #require(URL(string: "https://x.test"))
        )
        #expect(release.notesExcerpt(limit: 100) == "Short notes")
    }

    @Test func longNotesAreCutAtAWordWithEllipsis() throws {
        let release = try GitHubRelease(
            tagName: "v1", body: "alpha beta gamma delta", htmlURL: #require(URL(string: "https://x.test"))
        )
        #expect(release.notesExcerpt(limit: 12) == "alpha beta…")
    }
}
