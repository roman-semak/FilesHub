import Core
import Features
import Foundation
import Operations
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// Uninstall App through the window. The leftovers are scanned in a fake home in the temp
/// directory; the Trash operation runs on an in-memory file system that mirrors those paths, so
/// nothing on disk is moved, and the real `~/Library` and `/Applications` are never touched.
@MainActor
struct UninstallerUITests {
    private let memory = InMemoryProvider()
    private let root: URL
    private let appURL: URL
    private let exact: URL
    private let probable: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "dualpane-uninstaller-ui-\(UUID().uuidString)", directoryHint: .isDirectory)
        appURL = root.appending(path: "Applications/Notes.app", directoryHint: .isDirectory)
        exact = root.appending(path: "home/Library/Caches/com.example.Notes", directoryHint: .isDirectory)
        probable = root.appending(path: "home/Library/Application Support/Notes", directoryHint: .isDirectory)
        let contents = appURL.appending(path: "Contents", directoryHint: .isDirectory)
        for folder in [contents, exact, probable] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.example.Notes", "CFBundleName": "Notes"],
            format: .xml, options: 0
        )
        try plist.write(to: contents.appending(path: "Info.plist"))
    }

    private func environment(
        app: URL? = nil,
        running: Bool = false,
        quit: @escaping @MainActor @Sendable (String) -> Void = { _ in }
    ) -> UninstallerEnvironment {
        let chosen = app ?? appURL
        return UninstallerEnvironment(
            home: root.appending(path: "home", directoryHint: .isDirectory),
            systemLibrary: nil,
            ownBundleIdentifier: "app.dualpane.DualPane",
            ownBundleURL: nil,
            readsSignature: false,
            isRunning: { _ in running },
            quit: quit,
            chooseApp: { chosen }
        )
    }

    private func makeWindow() async throws -> DualPaneViewModel {
        for url in [appURL, exact, probable] {
            let path = try VFSPath(url.path)
            for folder in path.lineage.dropFirst() where await (try? memory.stat(folder)) == nil {
                try await memory.makeDirectory(folder)
            }
        }
        let window = DualPaneViewModel(
            left: PaneViewModel(provider: memory, path: .root),
            right: PaneViewModel(provider: memory, path: .root)
        )
        window.fileURLProvider = memory
        return window
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private func exists(_ url: URL) async throws -> Bool {
        try await (try? memory.stat(VFSPath(url.path))) != nil
    }

    @Test func reviewTrashAndUndo() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let window = try await makeWindow()
        window.uninstallerEnvironment = environment()
        window.perform(.uninstallApp, from: .left)
        try await waitFor { window.uninstaller?.isScanning == false }
        let model = try #require(window.uninstaller)
        #expect(model.leftovers.map(\.url.lastPathComponent).sorted() == ["Notes", "com.example.Notes"])
        #expect(model.isChecked(appURL))
        let found = Dictionary(uniqueKeysWithValues: model.leftovers.map { ($0.url.lastPathComponent, $0.url) })
        #expect(found["com.example.Notes"].map(model.isChecked) == true)
        #expect(found["Notes"].map(model.isChecked) == false, "probable matches start unchecked")

        await window.confirmUninstall(model)
        #expect(window.uninstaller == nil)
        #expect(try await !exists(appURL))
        #expect(try await !exists(exact))
        #expect(try await exists(probable))
        #expect(try await memory.listAll(InMemoryProvider.trashFolder).count == 2, "in the Trash, not deleted")
        #expect(window.uninstallNotice == nil)

        await window.history.undo()
        #expect(try await exists(appURL))
        #expect(try await exists(exact))
    }

    @Test func uncheckingEverythingButOneLeftover() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let window = try await makeWindow()
        window.uninstallerEnvironment = environment()
        await window.openUninstaller(for: appURL)
        let model = try #require(window.uninstaller)
        try await waitFor { !model.isScanning }
        model.setChecked(false, for: appURL)
        await window.confirmUninstall(model)
        #expect(try await exists(appURL))
        #expect(try await !exists(exact))
    }

    @Test func aRunningAppIsRefusedWithAnOfferToQuit() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let window = try await makeWindow()
        let quitRecorder = QuitRecorder()
        window.uninstallerEnvironment = environment(running: true, quit: { quitRecorder.ids.append($0) })
        await window.openUninstaller(for: appURL)
        #expect(window.uninstaller == nil)
        let notice = try #require(window.uninstallNotice)
        #expect(notice.quitBundleIdentifier == "com.example.Notes")
        window.quitApp(for: notice)
        #expect(quitRecorder.ids == ["com.example.Notes"])
        #expect(try await exists(appURL))
    }

    @Test func appleAppsAndNonAppsAreRefused() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let window = try await makeWindow()
        let apple = root.appending(path: "Applications/Mail.app", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: apple.appending(path: "Contents"),
            withIntermediateDirectories: true
        )
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.apple.mail"], format: .xml, options: 0
        ).write(to: apple.appending(path: "Contents/Info.plist"))
        window.uninstallerEnvironment = environment(app: apple)
        await window.openUninstaller(for: apple)
        #expect(window.uninstaller == nil)
        #expect(window.uninstallNotice?.quitBundleIdentifier == nil)
        #expect(window.uninstallNotice?.message.contains("Apple") == true)

        window.uninstallNotice = nil
        await window.openUninstaller(for: exact)
        #expect(window.uninstaller == nil)
        #expect(window.uninstallNotice != nil)
    }

    @Test func isAWindowCommand() {
        #expect(PaneCommand.uninstallApp.isWindowCommand)
    }
}

@MainActor
private final class QuitRecorder {
    var ids: [String] = []
}
