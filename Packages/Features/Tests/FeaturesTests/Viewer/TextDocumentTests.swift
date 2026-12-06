import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Features

struct TextDocumentTests {
    let server = InMemoryProvider(id: ProviderID("sftp-test"))
    let path: VFSPath

    init() async throws {
        path = try VFSPath("/srv/readme.txt")
        try await server.makeDirectory(VFSPath("/srv"))
    }

    private func put(_ data: Data, modified: Date = Date(timeIntervalSince1970: 1000)) async throws {
        try await server.writeAll(path, data: data, options: WriteOptions(overwrite: true, modified: modified))
    }

    @Test func roundTripKeepsEncodingBOMAndLineEndings() async throws {
        let original = try #require("Привіт\r\nсвіт\r\n".data(using: .utf16LittleEndian))
        try await put(Data([0xFF, 0xFE]) + original)
        let loader = TextDocumentLoader(provider: server)
        let document = try await loader.loadDocument(path)
        #expect(document.text == "Привіт\nсвіт\n")
        #expect(document.encoding == DetectedEncoding(.utf16LittleEndian, hasBOM: true))
        #expect(document.lineEnding == .crlf)

        let saved = try await TextDocumentSaver(provider: server).save(document.text + "ще\n", as: document)
        let expected = try #require("Привіт\r\nсвіт\r\nще\r\n".data(using: .utf16LittleEndian))
        #expect(try await server.readAll(path) == Data([0xFF, 0xFE]) + expected)
        #expect(saved.stamp.size == Int64(2 + expected.count))
    }

    @Test func windows1251RoundTrip() async throws {
        let data = try #require("Їжак\nґанок\n".data(using: .windowsCP1251))
        try await put(data)
        let document = try await TextDocumentLoader(provider: server).loadDocument(path)
        #expect(document.encoding.encoding == .windows1251)
        _ = try await TextDocumentSaver(provider: server).save(document.text, as: document)
        #expect(try await server.readAll(path) == data)
    }

    @Test func userChosenEncodingReinterpretsTheBytes() async throws {
        try await put(Data("café".utf8))
        let document = try await TextDocumentLoader(provider: server).loadDocument(path, encoding: .isoLatin1)
        #expect(document.text == "cafÃ©")
    }

    @Test func charactersTheEncodingLacksAreRefused() async throws {
        try await put(Data("abc".utf8))
        var document = try await TextDocumentLoader(provider: server).loadDocument(path)
        document.encoding = DetectedEncoding(.windows1252)
        await #expect(throws: ViewerError.cannotEncode(encoding: TextEncoding.windows1252.displayName)) {
            try await TextDocumentSaver(provider: server).save("ї", as: document)
        }
        #expect(try await server.readAll(path) == Data("abc".utf8))
    }

    @Test func saveDetectsAChangeUnderneath() async throws {
        try await put(Data("v1".utf8))
        let document = try await TextDocumentLoader(provider: server).loadDocument(path)
        try await put(Data("someone else".utf8), modified: Date(timeIntervalSince1970: 2000))
        let saver = TextDocumentSaver(provider: server)
        #expect(await !saver.isUnchanged(document))
        await #expect(throws: ViewerError.changedOnDisk(name: "readme.txt")) {
            try await saver.save("mine", as: document)
        }
        #expect(try await server.readAll(path) == Data("someone else".utf8))
        // The user chose "Overwrite".
        _ = try await saver.save("mine", as: document, overwritingChanges: true)
        #expect(try await server.readAll(path) == Data("mine".utf8))
    }

    @Test func saveDetectsADeletedFile() async throws {
        try await put(Data("v1".utf8))
        let document = try await TextDocumentLoader(provider: server).loadDocument(path)
        try await server.delete(path, recursive: false)
        await #expect(throws: ViewerError.changedOnDisk(name: "readme.txt")) {
            try await TextDocumentSaver(provider: server).save("x", as: document)
        }
    }

    @Test func consecutiveSavesUseTheNewStamp() async throws {
        try await put(Data("v1".utf8))
        let saver = TextDocumentSaver(provider: server)
        var document = try await TextDocumentLoader(provider: server).loadDocument(path)
        document = try await saver.save("v2", as: document)
        document = try await saver.save("v3", as: document)
        #expect(try await server.readAll(path) == Data("v3".utf8))
    }

    @Test func largeFilesAreViewOnly() async throws {
        let loader = TextDocumentLoader(provider: server, pageSize: 1024)
        try await put(Data(repeating: 0x41, count: 100))
        let small = try await loader.open(path)
        #expect(!small.isPaged)
        #expect(small.kind == .text(DetectedEncoding(.utf8)))
        let big = try VFSPath("/srv/huge.log")
        let size = Int(TextDocumentLoader.wholeFileLimit) + 10
        try await server.writeAll(big, data: Data(repeating: 0x0A, count: size))
        #expect(try await loader.open(big).isPaged)
        await #expect(throws: ViewerError.tooLargeToEdit(name: "huge.log", limit: TextDocumentLoader.wholeFileLimit)) {
            try await loader.loadDocument(big)
        }
    }

    @Test func foldersAreNotFiles() async throws {
        await #expect(throws: ViewerError.notAFile(name: "srv")) {
            try await TextDocumentLoader(provider: server).open(VFSPath("/srv"))
        }
    }
}
