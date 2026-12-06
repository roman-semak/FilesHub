import Core
import Foundation
import Testing
import VFS
@testable import Providers

/// Duplicate names, Workspace exports and shortcuts: Drive quirks the provider models.
struct GoogleDriveQuirkTests {
    private let setup = GoogleDriveSetup()

    private func path(_ string: String) throws -> VFSPath {
        try VFSPath(string)
    }

    // MARK: Duplicate names

    @Test func numberedNamesKeepTheExtension() {
        #expect(GoogleDriveNames.numbered("report.txt", 2) == "report (2).txt")
        #expect(GoogleDriveNames.numbered("notes", 3) == "notes (3)")
        #expect(GoogleDriveNames.numbered(".env", 2) == ".env (2)")
        #expect(GoogleDriveNames.numbered("a.tar.gz", 2) == "a.tar (2).gz")
        var namer = DriveNamer()
        #expect(["a", "a", "a (2)", "a"].map { namer.assign($0) } == ["a", "a (2)", "a (2) (2)", "a (3)"])
    }

    @Test func duplicatesAreAllListedAndNumbered() async throws {
        let provider = try await setup.provider()
        setup.fake.add("/D", "a.txt", data: Data("first".utf8))
        setup.fake.add("/D", "a.txt", data: Data("second".utf8))
        setup.fake.add("/D", "b.txt", data: Data("b".utf8))
        #expect(try await provider.listAll(path("/D")).map(\.name) == ["a.txt", "a (2).txt", "b.txt"])
        #expect(try await provider.readAll(path("/D/a.txt")) == Data("first".utf8))
        #expect(try await provider.readAll(path("/D/a (2).txt")) == Data("second".utf8))
        #expect(try await provider.isDuplicate(path("/D/a.txt")))
        #expect(try await provider.isDuplicate(path("/D/a (2).txt")))
        #expect(try await !provider.isDuplicate(path("/D/b.txt")))
    }

    @Test func duplicatesAreAnnotatedWithAWarning() async throws {
        let provider = try await setup.provider()
        #expect(provider.capabilities.contains(.annotations))
        setup.fake.add("/D", "a.txt", data: Data("first".utf8))
        setup.fake.add("/D", "a.txt", data: Data("second".utf8))
        setup.fake.add("/D", "b.txt", data: Data("b".utf8))
        setup.fake.add("/E", "c.txt", data: Data("c".utf8))
        let items = try await provider.listAll(path("/D")) + provider.listAll(path("/E"))
        let calls = setup.fake.calls.count
        let notes = await provider.annotations(for: items)
        #expect(try Set(notes.keys) == [path("/D/a.txt"), path("/D/a (2).txt")])
        let note = try #require(notes[path("/D/a (2).txt")])
        #expect(note.severity == .warning)
        #expect(note.message == GoogleDriveProvider.duplicateMessage(drive: "a.txt", shown: "a (2).txt"))
        #expect(note.message.contains("a (2).txt"))
        // Answered from the listings just made: no requests.
        #expect(setup.fake.calls.count == calls)
    }

    @Test func itemsOfFoldersNotListedGetNoAnnotation() async throws {
        let provider = try await setup.provider()
        setup.fake.add("/D", "a.txt")
        setup.fake.add("/D", "a.txt")
        let unlisted = try [FileItem(path: path("/D/a.txt"), kind: .file), FileItem(path: .root, kind: .directory)]
        #expect(await provider.annotations(for: unlisted).isEmpty)
        #expect(await provider.annotations(for: []).isEmpty)
    }

    @Test func numbersSkipNamesThatAreTaken() async throws {
        let provider = try await setup.provider()
        setup.fake.add("/D", "a.txt", data: Data("first".utf8))
        setup.fake.add("/D", "a.txt", data: Data("second".utf8))
        setup.fake.add("/D", "a (2).txt", data: Data("real".utf8))
        // Drive's order puts `a (2).txt` first (a space sorts before a dot).
        #expect(try await provider.listAll(path("/D")).map(\.name) == ["a (2).txt", "a.txt", "a (3).txt"])
        #expect(try await provider.readAll(path("/D/a (2).txt")) == Data("real".utf8))
        #expect(try await provider.readAll(path("/D/a (3).txt")) == Data("second".utf8))
        #expect(try await !provider.isDuplicate(path("/D/a (2).txt")))
    }

    @Test func writingOntoADuplicatedNameIsRefused() async throws {
        let provider = try await setup.provider()
        setup.fake.add("/D", "a.txt", data: Data("first".utf8))
        setup.fake.add("/D", "a.txt", data: Data("second".utf8))
        setup.fake.put("/src.txt", Data("new".utf8))
        for name in ["a.txt", "a (2).txt"] {
            await expectDriveError(.ambiguousName("a.txt")) {
                _ = try await provider.write(path("/D/\(name)"), options: WriteOptions(overwrite: true))
            }
            await expectDriveError(.ambiguousName("a.txt")) {
                try await provider.copy(
                    path("/src.txt"), to: path("/D/\(name)"), options: WriteOptions(overwrite: true)
                ) { _ in }
            }
            await expectVFSError("alreadyExists") {
                _ = try await provider.write(path("/D/\(name)"), options: WriteOptions())
            }
        }
        #expect(setup.fake.content("/D/a.txt") == Data("first".utf8))
        #expect(!setup.fake.calls.contains("upload.start"))
    }

    @Test func renamingADuplicateResolvesIt() async throws {
        let provider = try await setup.provider()
        setup.fake.add("/D", "a.txt", data: Data("first".utf8))
        let second = setup.fake.add("/D", "a.txt", data: Data("second".utf8))
        try await provider.move(path("/D/a (2).txt"), to: path("/D/c.txt"))
        #expect(setup.fake.item(id: second)?.name == "c.txt")
        #expect(try await !provider.isDuplicate(path("/D/a.txt")))
        try await provider.writeAll(
            path("/D/a.txt"),
            data: Data("replaced".utf8),
            options: WriteOptions(overwrite: true)
        )
        #expect(setup.fake.names(in: "/D") == ["a.txt", "c.txt"])
        #expect(setup.fake.content("/D/a.txt") == Data("replaced".utf8))
    }

    @Test func trashingADuplicateTrashesThatOne() async throws {
        let provider = try await setup.provider()
        let first = setup.fake.add("/D", "a.txt", data: Data("first".utf8))
        let second = setup.fake.add("/D", "a.txt", data: Data("second".utf8))
        _ = try await provider.trash(path("/D/a (2).txt"))
        #expect(setup.fake.item(id: second)?.trashed == true)
        #expect(setup.fake.item(id: first)?.trashed == false)
        #expect(try await provider.listAll(path("/D")).map(\.name) == ["a.txt"])
    }

    // MARK: Google Docs and friends

    @Test func workspaceFilesAreListedAsExports() async throws {
        let provider = try await setup.provider()
        setup.fake.add("/W", "Plan", data: Data("DOCX".utf8), mimeType: GoogleDriveExport.document.rawValue)
        setup.fake.add("/W", "Budget", data: Data("XLSX".utf8), mimeType: GoogleDriveExport.spreadsheet.rawValue)
        setup.fake.add("/W", "Deck", data: Data("PPTX".utf8), mimeType: GoogleDriveExport.presentation.rawValue)
        setup.fake.add("/W", "Sketch", data: Data("PDF".utf8), mimeType: GoogleDriveExport.drawing.rawValue)
        setup.fake.add("/W", "Survey", mimeType: "application/vnd.google-apps.form")
        let items = try await provider.listAll(path("/W"))
        #expect(items.map(\.name) == ["Budget.xlsx", "Deck.pptx", "Plan.docx", "Sketch.pdf"])
        #expect(items.allSatisfy { $0.kind == .file && $0.size == nil })
    }

    @Test func exportsAreReadWholeAndSliced() async throws {
        let provider = try await setup.provider(chunkSize: 4)
        setup.fake.add("/W", "Plan", data: Data("exported bytes".utf8), mimeType: GoogleDriveExport.document.rawValue)
        #expect(try await provider.readAll(path("/W/Plan.docx")) == Data("exported bytes".utf8))
        #expect(try await provider.readAll(path("/W/Plan.docx"), range: 9 ..< 14) == Data("bytes".utf8))
        #expect(!setup.fake.calls.contains("files.media"))
        #expect(setup.fake.calls.filter { $0 == "files.export" }.count == 2)
    }

    @Test func exportsAreReadOnlyAndKeepTheirExtension() async throws {
        let provider = try await setup.provider()
        let id = setup.fake.add("/W", "Plan", data: Data("DOCX".utf8), mimeType: GoogleDriveExport.document.rawValue)
        await expectDriveError(.readOnlyExport("Plan.docx")) {
            _ = try await provider.write(path("/W/Plan.docx"), options: WriteOptions(overwrite: true))
        }
        await expectDriveError(.exportExtensionRequired("docx")) {
            try await provider.move(path("/W/Plan.docx"), to: path("/W/Plan.txt"))
        }
        try await provider.move(path("/W/Plan.docx"), to: path("/W/Roadmap.docx"))
        #expect(setup.fake.item(id: id)?.name == "Roadmap")
        try await provider.copy(path("/W/Roadmap.docx"), to: path("/W/Copy.docx"), options: WriteOptions()) { _ in }
        #expect(setup.fake.names(in: "/W") == ["Copy", "Roadmap"])
        #expect(try await provider.listAll(path("/W")).map(\.name) == ["Copy.docx", "Roadmap.docx"])
    }

    @Test func exportNameCollidingWithAFileIsNumbered() async throws {
        let provider = try await setup.provider()
        setup.fake.add("/W", "Plan", mimeType: GoogleDriveExport.document.rawValue)
        setup.fake.add("/W", "Plan.docx", data: Data("real".utf8))
        #expect(try await provider.listAll(path("/W")).map(\.name) == ["Plan.docx", "Plan (2).docx"])
        #expect(try await provider.readAll(path("/W/Plan (2).docx")) == Data("real".utf8))
        #expect(try await provider.isDuplicate(path("/W/Plan.docx")))
    }

    // MARK: Shortcuts

    @Test func folderShortcutListsItsTarget() async throws {
        let provider = try await setup.provider()
        setup.fake.put("/Real/inner.txt", Data("inside".utf8))
        let target = try #require(setup.fake.item("/Real")?.id)
        setup.fake.add("/Links", "Real link", mimeType: GoogleDriveAPI.shortcutType, shortcutTo: target)
        let link = try await provider.stat(path("/Links/Real link"))
        #expect(link.kind == .directory)
        #expect(try await provider.listAll(path("/Links/Real link")).map(\.name) == ["inner.txt"])
        #expect(try await provider.readAll(path("/Links/Real link/inner.txt")) == Data("inside".utf8))
        // Deleting the shortcut leaves the folder it points to alone.
        try await provider.delete(path("/Links/Real link"), recursive: false)
        #expect(setup.fake.content("/Real/inner.txt") == Data("inside".utf8))
        #expect(setup.fake.names(in: "/Links").isEmpty)
    }

    @Test func fileShortcutReadsItsTargetAndIsNotWrittenThrough() async throws {
        let provider = try await setup.provider()
        let target = setup.fake.put("/data.bin", Data("target bytes".utf8))
        setup.fake.add("/Links", "data link", mimeType: GoogleDriveAPI.shortcutType, shortcutTo: target)
        #expect(try await provider.readAll(path("/Links/data link")) == Data("target bytes".utf8))
        await expectDriveError(.shortcutIsReadOnly("data link")) {
            _ = try await provider.write(path("/Links/data link"), options: WriteOptions(overwrite: true))
        }
        try await provider.copy(path("/Links/data link"), to: path("/copy.bin"), options: WriteOptions()) { _ in }
        #expect(setup.fake.content("/copy.bin") == Data("target bytes".utf8))
    }
}
