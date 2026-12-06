import AppKit
import Core
import Features
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// The viewer/editor model against an in-memory "server", without windows.
@MainActor
struct ViewerTests {
    private let server = InMemoryProvider(id: ProviderID("sftp:test"), chunkSize: 4096)

    private func put(_ data: Data, at path: String) async throws -> VFSPath {
        let vfsPath = try VFSPath(path)
        try await server.writeAll(vfsPath, data: data, options: WriteOptions(overwrite: true))
        return vfsPath
    }

    @Test func keysOpenTheViewerAndEditor() {
        #expect(Keymap.standard.paneCommand(keyCode: 99, modifiers: []) == .view)
        #expect(Keymap.standard.paneCommand(keyCode: 118, modifiers: []) == .edit)
        #expect(Keymap.standard.paneCommand(keyCode: 118, modifiers: [.shift]) == .editBuiltIn)
        #expect(PaneCommand.view.isWindowCommand && PaneCommand.editBuiltIn.isWindowCommand)
    }

    @Test func textFileOpensAsTextWithLanguage() async throws {
        let path = try await put(Data("let a = 1\r\n".utf8), at: "/main.swift")
        let model = ViewerModel(provider: server, path: path, editing: false)
        await model.load()
        #expect(model.mode == .text)
        #expect(model.language == .swift)
        #expect(model.currentText == "let a = 1\n")
        #expect(model.document?.lineEnding == .crlf)
        #expect(!model.isEditable)
        #expect(model.readOnlyReason == nil)
    }

    @Test func binaryFileOpensAsHex() async throws {
        let path = try await put(Data([0, 1, 2, 0x41]), at: "/blob.bin")
        let model = ViewerModel(provider: server, path: path, editing: false)
        await model.load()
        #expect(model.mode == .hex)
        #expect(model.currentText.hasPrefix("00000000  00 01 02 41"))
        #expect(model.availableModes == [.text, .hex])
    }

    @Test func imageFileOpensAsImage() async throws {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        let path = try await put(png, at: "/dot.png")
        let model = ViewerModel(provider: server, path: path, editing: false)
        await model.load()
        #expect(model.mode == .image)
        #expect(model.image != nil)
        await model.show(.hex)
        #expect(model.currentText.hasPrefix("00000000  89 50 4E 47"))
    }

    @Test func encodingCanBeSwitched() async throws {
        let path = try await put(Data("café".utf8), at: "/a.txt")
        let model = ViewerModel(provider: server, path: path, editing: false)
        await model.load()
        await model.reinterpret(as: .isoLatin1)
        #expect(model.currentText == "cafÃ©")
        #expect(model.encoding?.encoding == .isoLatin1)
    }

    @Test func editorSavesThroughTheProvider() async throws {
        let path = try await put(Data("old\r\n".utf8), at: "/notes.txt")
        let model = ViewerModel(provider: server, path: path, editing: true)
        let textView = NSTextView(usingTextLayoutManager: false)
        model.attach(textView)
        await model.load()
        #expect(model.isEditable)
        textView.string = "new\nline\n"
        model.textDidChange()
        #expect(model.isDirty)
        #expect(await model.save() == .saved)
        #expect(!model.isDirty)
        #expect(try await server.readAll(path) == Data("new\r\nline\r\n".utf8))
    }

    @Test func editorReportsAConflictAndCanOverwrite() async throws {
        let path = try await put(Data("v1".utf8), at: "/notes.txt")
        let model = ViewerModel(provider: server, path: path, editing: true)
        let textView = NSTextView(usingTextLayoutManager: false)
        model.attach(textView)
        await model.load()
        try await server.writeAll(path, data: Data("theirs!".utf8), options: WriteOptions(overwrite: true))
        textView.string = "mine"
        model.textDidChange()
        #expect(await model.save() == .conflict)
        #expect(try await server.readAll(path) == Data("theirs!".utf8))
        #expect(model.isDirty)
        #expect(await model.save(overwritingChanges: true) == .saved)
        #expect(try await server.readAll(path) == Data("mine".utf8))
    }

    @Test func reloadDiscardsEdits() async throws {
        let path = try await put(Data("v1".utf8), at: "/notes.txt")
        let model = ViewerModel(provider: server, path: path, editing: true)
        let textView = NSTextView(usingTextLayoutManager: false)
        model.attach(textView)
        await model.load()
        try await server.writeAll(path, data: Data("v2".utf8), options: WriteOptions(overwrite: true))
        textView.string = "mine"
        model.textDidChange()
        await model.reload()
        #expect(!model.isDirty)
        #expect(textView.string == "v2")
    }

    @Test func largeFilesArePagedAndReadOnly() async throws {
        let line = Data("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcde\n".utf8) // 64 bytes
        var data = Data()
        let lines = Int(TextDocumentLoader.wholeFileLimit) / line.count + 100
        data.reserveCapacity(lines * line.count)
        for _ in 0 ..< lines {
            data.append(line)
        }
        let path = try await put(data, at: "/huge.log")
        let model = ViewerModel(provider: server, path: path, editing: true)
        await model.load()
        #expect(model.isPaged)
        #expect(!model.isEditable)
        #expect(model.readOnlyReason != nil)
        let first = try #require(model.window)
        #expect(first.lowerBound == 0)
        #expect(Int(first.upperBound) % line.count == 0) // ends after a whole line
        await model.nextPage()
        let second = try #require(model.window)
        #expect(second.lowerBound == first.upperBound)
        await model.previousPage()
        #expect(model.window?.upperBound == second.lowerBound)
        await model.goToOffset(Int64(data.count) - 10)
        #expect(model.window?.upperBound == Int64(data.count))
        #expect(model.currentText.hasSuffix("abcde\n"))
    }
}
