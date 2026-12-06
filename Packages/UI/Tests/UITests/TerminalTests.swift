import AppKit
import Core
import Features
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import UI

/// Records what the launcher would open, without opening real apps.
@MainActor
private final class OpenLog {
    var opened: [(folder: URL, app: URL)] = []
    var failure: (any Error)?
}

/// Choosing the terminal app and opening the pane's folder in it.
@MainActor
struct TerminalTests {
    private func launcher(
        installed: Set<TerminalApp>, preferred: TerminalApp = .terminal, log: OpenLog = OpenLog()
    ) -> TerminalLauncher {
        TerminalLauncher(
            applicationURL: { id in
                TerminalApp.allCases.first { $0.bundleIdentifier == id && installed.contains($0) }
                    .map { URL(fileURLWithPath: "/Applications/\($0.rawValue).app") }
            },
            openFolder: { folder, app in
                if let failure = log.failure {
                    throw failure
                }
                log.opened.append((folder, app))
            },
            preferred: { preferred }
        )
    }

    @Test func preferredAppWhenInstalled() {
        let resolved = launcher(installed: [.terminal, .ghostty], preferred: .ghostty).resolve()
        #expect(resolved?.app == .ghostty)
        #expect(resolved?.url.lastPathComponent == "ghostty.app")
    }

    @Test func fallsBackToTerminalThenAnyInstalled() {
        #expect(launcher(installed: [.terminal, .warp], preferred: .iTerm2).resolve()?.app == .terminal)
        #expect(launcher(installed: [.warp], preferred: .iTerm2).resolve()?.app == .warp)
        #expect(launcher(installed: []).resolve() == nil)
        #expect(launcher(installed: [.warp, .terminal]).installedApps == [.terminal, .warp])
    }

    @Test func savedPreferenceIsRead() throws {
        let defaults = try #require(UserDefaults(suiteName: "TerminalTests-\(UUID().uuidString)"))
        #expect(TerminalApp.preferred(in: defaults) == .terminal)
        defaults.set(TerminalApp.iTerm2.rawValue, forKey: TerminalApp.preferenceKey)
        #expect(TerminalApp.preferred(in: defaults) == .iTerm2)
        defaults.set("unknown-app", forKey: TerminalApp.preferenceKey)
        #expect(TerminalApp.preferred(in: defaults) == .terminal)
    }

    @Test func openErrorsKeepTheUnderlyingError() async {
        let log = OpenLog()
        log.failure = CocoaError(.fileNoSuchFile)
        await #expect(throws: TerminalError.self) {
            try await launcher(installed: [.terminal], log: log).open(URL(fileURLWithPath: "/tmp"))
        }
        await #expect(throws: TerminalError.self) {
            try await launcher(installed: []).open(URL(fileURLWithPath: "/tmp"))
        }
    }

    @Test func commandOpensLocalPaneFolderOnly() async throws {
        let disk = InMemoryProvider(id: ProviderID("local"))
        let server = InMemoryProvider(id: ProviderID("sftp:server"))
        try await disk.makeDirectory(VFSPath("/Users"))
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: disk, path: VFSPath("/Users")),
            right: PaneViewModel(provider: server, path: VFSPath("/"))
        )
        window.fileURLProvider = disk
        let log = OpenLog()
        window.terminal = launcher(installed: [.terminal], log: log)

        #expect(window.canPerform(.openInTerminal, from: .left))
        #expect(!window.canPerform(.openInTerminal, from: .right))
        #expect(Keymap.standard.paneCommand(keyCode: 17, modifiers: [.control, .option]) == .openInTerminal)

        window.perform(.openInTerminal, from: .right)
        window.perform(.openInTerminal, from: .left)
        for _ in 0 ..< 50 where log.opened.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(log.opened.map(\.folder.path) == ["/Users"])
        #expect(log.opened.first?.app.lastPathComponent == "terminal.app")
    }

    @Test func failureIsShownToTheUser() async throws {
        let disk = InMemoryProvider(id: ProviderID("local"))
        let window = try DualPaneViewModel(
            left: PaneViewModel(provider: disk, path: VFSPath("/")),
            right: PaneViewModel(provider: disk, path: VFSPath("/"))
        )
        window.fileURLProvider = disk
        window.terminal = launcher(installed: [])
        window.perform(.openInTerminal, from: .left)
        for _ in 0 ..< 50 where window.operations.failureMessage == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(window.operations.failureMessage == TerminalError.noTerminalInstalled.errorDescription)
    }
}
