import Foundation
import Testing
@testable import Providers

/// Answers shaped like those of real servers. Each differs in prefixes, href form and extras.
struct PropfindParserTests {
    private let base = URL(string: "https://dav.example.com/")!

    @Test func apacheModDav() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:" xmlns:ns0="DAV:">
        <D:response xmlns:lp1="DAV:" xmlns:lp2="http://apache.org/dav/props/">
        <D:href>/files/</D:href>
        <D:propstat><D:prop>
        <lp1:resourcetype><D:collection/></lp1:resourcetype>
        <lp1:creationdate>2024-03-01T10:00:00Z</lp1:creationdate>
        <lp1:getlastmodified>Fri, 01 Mar 2024 10:00:00 GMT</lp1:getlastmodified>
        </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
        </D:response>
        <D:response xmlns:lp1="DAV:" xmlns:lp2="http://apache.org/dav/props/">
        <D:href>/files/Report%202024.pdf</D:href>
        <D:propstat><D:prop>
        <lp1:resourcetype/>
        <lp1:getcontentlength>12345</lp1:getcontentlength>
        <lp1:getlastmodified>Sat, 02 Mar 2024 11:30:00 GMT</lp1:getlastmodified>
        <lp2:executable>F</lp2:executable>
        </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
        </D:response>
        </D:multistatus>
        """
        let entries = try #require(PropfindParser.parse(Data(xml.utf8), base: base))
        #expect(entries.count == 2)
        #expect(entries[0] == PropfindEntry(
            components: ["files"], isCollection: true, size: nil,
            modified: Date(timeIntervalSince1970: 1_709_287_200), created: Date(timeIntervalSince1970: 1_709_287_200)
        ))
        #expect(entries[1].components == ["files", "Report 2024.pdf"])
        #expect(!entries[1].isCollection)
        #expect(entries[1].size == 12345)
        #expect(entries[1].modified == Date(timeIntervalSince1970: 1_709_379_000))
    }

    @Test func nginxWithFullURLsAndDefaultNamespace() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8" ?>
        <multistatus xmlns="DAV:">
        <response><href>https://dav.example.com/share/%D0%A4%D0%BE%D1%82%D0%BE/</href>
        <propstat><prop><resourcetype><collection/></resourcetype>
        <getlastmodified>Mon, 04 Mar 2024 08:00:00 GMT</getlastmodified></prop>
        <status>HTTP/1.1 200 OK</status></propstat></response>
        <response><href>https://dav.example.com/share/%D0%A4%D0%BE%D1%82%D0%BE/a%23b%3F.txt</href>
        <propstat><prop><resourcetype/><getcontentlength>3</getcontentlength></prop>
        <status>HTTP/1.1 200 OK</status></propstat></response>
        </multistatus>
        """
        let entries = try #require(PropfindParser.parse(Data(xml.utf8), base: base))
        #expect(entries.map(\.components) == [["share", "Фото"], ["share", "Фото", "a#b?.txt"]])
        #expect(entries.map(\.isCollection) == [true, false])
    }

    @Test func nextcloudWithMissingPropertiesUnder404() throws {
        let xml = """
        <?xml version="1.0"?>
        <d:multistatus xmlns:d="DAV:" xmlns:s="http://sabredav.org/ns" xmlns:oc="http://owncloud.org/ns"
         xmlns:nc="http://nextcloud.org/ns">
        <d:response><d:href>/remote.php/dav/files/roman/Documents/</d:href>
        <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype>
        <d:getlastmodified>Tue, 05 Mar 2024 09:15:00 GMT</d:getlastmodified></d:prop>
        <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
        <d:propstat><d:prop><d:getcontentlength/><d:creationdate/></d:prop>
        <d:status>HTTP/1.1 404 Not Found</d:status></d:propstat></d:response>
        <d:response><d:href>/remote.php/dav/files/roman/Documents/notes.md</d:href>
        <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>42</d:getcontentlength>
        <oc:fileid>123</oc:fileid></d:prop>
        <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
        <d:propstat><d:prop><d:creationdate/></d:prop>
        <d:status>HTTP/1.1 404 Not Found</d:status></d:propstat></d:response>
        </d:multistatus>
        """
        let entries = try #require(PropfindParser.parse(Data(xml.utf8), base: base))
        #expect(entries.count == 2)
        #expect(entries[0].isCollection)
        #expect(entries[0].size == nil)
        #expect(entries[0].created == nil)
        #expect(entries[1].components.last == "notes.md")
        #expect(entries[1].size == 42)
    }

    @Test func fractionalCreationDatesAndGarbage() {
        #expect(PropfindParser.isoDate("2024-03-01T10:00:00.123Z") != nil)
        #expect(PropfindParser.httpDate("not a date") == nil)
        #expect(PropfindParser.parse(Data("<html>login page</html".utf8), base: base) == nil)
        let empty = """
        <?xml version="1.0"?><D:multistatus xmlns:D="DAV:"></D:multistatus>
        """
        #expect(PropfindParser.parse(Data(empty.utf8), base: base) == [])
    }

    @Test func externalEntitiesAreNotLoaded() {
        let xml = """
        <?xml version="1.0"?>
        <!DOCTYPE d [<!ENTITY x SYSTEM "file:///etc/passwd">]>
        <D:multistatus xmlns:D="DAV:"><D:response><D:href>/a&x;</D:href>
        <D:propstat><D:prop><D:resourcetype/></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
        </D:response></D:multistatus>
        """
        let entries = PropfindParser.parse(Data(xml.utf8), base: base) ?? []
        #expect(!entries.contains { $0.components.joined().contains("root:") })
    }
}
