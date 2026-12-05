import Core
import Testing

struct VFSPathTests {
    @Test func parsesAndNormalizes() throws {
        #expect(try VFSPath("/").isRoot)
        #expect(try VFSPath("//a///b/").components == ["a", "b"])
        #expect(try VFSPath("/a/./b/../c").string == "/a/c")
        #expect(try VFSPath("/../..").isRoot)
    }

    @Test func lineageGoesFromRootToSelf() throws {
        #expect(try VFSPath("/a/b").lineage.map(\.string) == ["/", "/a", "/a/b"])
        #expect(VFSPath.root.lineage == [.root])
    }

    @Test func rejectsRelativePaths() {
        #expect(throws: CoreError.notAbsolute("a/b")) { try VFSPath("a/b") }
        #expect(throws: CoreError.notAbsolute("")) { try VFSPath("") }
    }

    @Test func appendingAndParent() throws {
        let path = try VFSPath.root.appending("Users").appending("roman")
        #expect(path.string == "/Users/roman")
        #expect(path.name == "roman")
        #expect(path.parent?.string == "/Users")
        #expect(VFSPath.root.parent == nil)
        #expect(VFSPath.root.name == "/")
    }

    @Test(arguments: ["", ".", "..", "a/b", "/"])
    func appendingRejectsInvalidNames(_ name: String) {
        #expect(throws: CoreError.invalidName(name)) { try VFSPath.root.appending(name) }
    }

    @Test func unicodeNamesArePreservedNotNormalized() throws {
        let nfc = "Привіт-é" // precomposed é
        let nfd = "Привіт-e\u{301}" // e + combining acute
        let a = try VFSPath.root.appending(nfc)
        let b = try VFSPath.root.appending(nfd)
        #expect(a.name == nfc)
        #expect(a != b, "providers may treat NFC/NFD as distinct files")
        #expect(Set([a, b]).count == 2)
    }

    @Test func prefix() throws {
        let parent = try VFSPath("/a/b")
        #expect(try VFSPath("/a/b/c").hasPrefix(parent))
        #expect(try VFSPath("/a/b").hasPrefix(parent))
        #expect(try !VFSPath("/a/bc").hasPrefix(parent))
    }

    @Test func errorsAreLocalized() {
        #expect(CoreError.invalidName("x/y").errorDescription?.contains("x/y") == true)
    }
}

struct FileItemTests {
    @Test func hiddenDefaultsFromDotfileName() throws {
        #expect(try FileItem(path: VFSPath("/.git"), kind: .directory).isHidden)
        #expect(try !FileItem(path: VFSPath("/src"), kind: .directory).isHidden)
        #expect(try !FileItem(path: VFSPath("/.git"), kind: .directory, isHidden: false).isHidden)
    }
}
