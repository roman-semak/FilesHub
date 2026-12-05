import Core
import Foundation
import Testing
@testable import Providers

struct FTPListingParserTests {
    private static func utc(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 0,
        _ minute: Int = 0,
        _ second: Int = 0
    ) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        ))
    }

    private let now = utc(2026, 12, 5, 15) ?? Date()

    @Test func mlsdFromPyftpdlibAndProFTPD() {
        let text = """
        type=cdir;perm=elcmp;modify=20261205145749; .
        type=pdir;modify=20261205145749; ..
        modify=20261205145749;perm=radfwMT;size=1054;type=file;unique=100000dg4637efc; a.py
        type=dir;modify=20250101093000;perm=flcdmpe;UNIX.mode=0755; My Folder
        type=OS.unix=slink:/etc;modify=20240101000000; etc-link
        Type=file;Size=0;Modify=20261205145749.123; ;semicolon; name
        """
        let entries = FTPListingParser.parseMLSD(text)
        #expect(entries.map(\.name) == ["a.py", "My Folder", "etc-link", ";semicolon; name"])
        #expect(entries[0] == FTPListingEntry(
            name: "a.py", kind: .file, size: 1054, modified: Self.utc(2026, 12, 5, 14, 57, 49)
        ))
        #expect(entries[1].kind == .directory && entries[1].permissions == 0o755 && entries[1].size == nil)
        #expect(entries[2].kind == .symlink)
        #expect(entries[3].size == 0 && entries[3].modified == Self.utc(2026, 12, 5, 14, 57, 49))
    }

    @Test func mlstFactLineWithFullPath() {
        let entry = FTPListingParser.parseMLSxLine(" type=file;size=12;modify=20260101000000; /home/u/report.txt")
        #expect(entry?.name == "report.txt" && entry?.size == 12)
    }

    @Test func unixListingVariants() {
        let text = """
        total 12
        drwxr-xr-x   2 ftp      ftp          4096 Dec  5 14:57 Documents
        -rw-r--r--   1 owner    group     1048576 Jan 15  2024 archive 2024.zip
        -rw-r--r--   1 owner    group           7 Dec 31 23:59 future-looking.txt
        lrwxrwxrwx   1 root     root            7 Mar  3 10:00 lib -> usr/lib
        -rw-------    1 1000     1000           42 Jun  1 08:05  leading space.txt
        -rwxr-xr-x 1 ftp ftp 100 Nov 30 09:00 no-group-padding.sh
        drwxr-xr-x   3 ftp      ftp          4096 Dec  1 10:00 .
        drwxr-xr-x   3 ftp      ftp          4096 Dec  1 10:00 ..
        -rw-r--r--+  1 user     staff          10 Feb 29  2024 acl.txt
        """
        let entries = FTPListingParser.parseLIST(text, now: now)
        #expect(entries.map(\.name) == [
            "Documents", "archive 2024.zip", "future-looking.txt", "lib", "leading space.txt",
            "no-group-padding.sh", "acl.txt",
        ])
        #expect(entries[0].kind == .directory && entries[0].size == nil && entries[0].permissions == 0o755)
        #expect(entries[0].modified == Self.utc(2026, 12, 5, 14, 57))
        #expect(entries[1].size == 1_048_576 && entries[1].modified == Self.utc(2024, 1, 15))
        // Dec 31 would be in the future this year, so it's from last year.
        #expect(entries[2].modified == Self.utc(2025, 12, 31, 23, 59))
        #expect(entries[3].kind == .symlink && entries[3].symlinkTarget == "usr/lib")
        #expect(entries[4].permissions == 0o600)
        #expect(entries[5].permissions == 0o755)
    }

    @Test func dosAndIISListing() {
        let text = """
        12-05-26  02:57PM       <DIR>          Web Site
        01-15-2024  09:30         1054 index.html
        07-04-99  12:00AM                    0 old.txt
        """
        let entries = FTPListingParser.parseLIST(text, now: now)
        #expect(entries.map(\.name) == ["Web Site", "index.html", "old.txt"])
        #expect(entries[0].kind == .directory && entries[0].modified == Self.utc(2026, 12, 5, 14, 57))
        #expect(entries[1].size == 1054 && entries[1].modified == Self.utc(2024, 1, 15, 9, 30))
        #expect(entries[2].modified == Self.utc(1999, 7, 4, 0, 0))
    }

    @Test func garbageIsSkipped() {
        #expect(FTPListingParser.parseLIST("hello world\n\n   \n", now: now).isEmpty)
        #expect(FTPListingParser.parseMLSD("no-facts-or-name").isEmpty)
        #expect(FTPListingParser.parseMLSxTime("2026") == nil)
    }
}
