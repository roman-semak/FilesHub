import AppKit
import Features
import Foundation

/// What to ask before quitting while edited copies have changes the server doesn't have.
public enum QuitQuestion: Equatable, Sendable {
    /// Changes not uploaded yet (names of the files).
    case unuploaded([String])
    /// The upload was tried and these files still failed (or are in conflict).
    case uploadFailed([String])
}

/// The user's answer to a ``QuitQuestion``.
public enum QuitAnswer: Sendable {
    /// Upload the changes, then quit (only offered for ``QuitQuestion/unuploaded(_:)``).
    case uploadAndQuit
    /// Quit; the copies stay in the cache and go to the Trash at the next launch.
    case quitAnyway
    /// Don't quit.
    case cancel
}

public extension RemoteEditsModel {
    /// Called when the app is about to quit. Returns whether it may quit.
    ///
    /// - Parameter ask: shows the question; the app uses ``askWithAlert(_:)``, tests a script.
    func prepareToQuit(ask: @MainActor (QuitQuestion) async -> QuitAnswer = askWithAlert) async -> Bool {
        let pending = await sessionsWithUnuploadedChanges()
        guard !pending.isEmpty else { return true }
        switch await ask(.unuploaded(pending.map(\.name))) {
        case .cancel:
            return false
        case .quitAnyway:
            return true
        case .uploadAndQuit:
            for session in pending {
                await remoteEditor.flush(session.id)
            }
            let failed = await sessionsWithUnuploadedChanges()
            guard !failed.isEmpty else { return true }
            return await ask(.uploadFailed(failed.map(\.name))) == .quitAnyway
        }
    }

    /// Sessions whose copy has changes the server doesn't have (pending, failed or in conflict).
    func sessionsWithUnuploadedChanges() async -> [RemoteEditSession] {
        var result: [RemoteEditSession] = []
        for session in sessions where await remoteEditor.hasUnuploadedChanges(session.id) {
            result.append(session)
        }
        return result
    }

    /// Asks with a modal `NSAlert` (quitting has no window to attach a sheet to).
    static func askWithAlert(_ question: QuitQuestion) async -> QuitAnswer {
        let alert = NSAlert()
        alert.alertStyle = .warning
        switch question {
        case let .unuploaded(names):
            alert.messageText = String(localized: "Some edited files haven’t been uploaded", bundle: .module)
            alert.informativeText = names.joined(separator: "\n")
            alert.addButton(withTitle: String(localized: "Upload and Quit", bundle: .module))
            alert.addButton(withTitle: String(localized: "Quit Anyway", bundle: .module))
            alert.addButton(withTitle: String(localized: "Cancel", bundle: .module))
            switch alert.runModal() {
            case .alertFirstButtonReturn: return .uploadAndQuit
            case .alertSecondButtonReturn: return .quitAnyway
            default: return .cancel
            }
        case let .uploadFailed(names):
            alert.messageText = String(localized: "Some files couldn’t be uploaded", bundle: .module)
            alert.informativeText = names.joined(separator: "\n") + "\n\n" + String(
                localized: "If you quit, their local copies go to the Trash the next time DualPane opens.",
                bundle: .module
            )
            alert.addButton(withTitle: String(localized: "Cancel", bundle: .module))
            alert.addButton(withTitle: String(localized: "Quit Anyway", bundle: .module))
            return alert.runModal() == .alertSecondButtonReturn ? .quitAnyway : .cancel
        }
    }
}
