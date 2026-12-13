import AppKit

/// The user's answer when quitting would interrupt file operations.
public enum OperationsQuitAnswer: Sendable {
    /// Don't quit; the operations go on.
    case keepRunning
    /// Cancel the operations, then quit.
    case quitAnyway
}

/// Asks about unfinished operations before quitting. The app uses ``AlertQuitOperationsPrompt``,
/// tests a script.
@MainActor
public protocol QuitOperationsPrompting {
    /// - Parameter titles: one per unfinished operation; may be empty strings.
    func askAboutUnfinishedOperations(_ titles: [String]) async -> OperationsQuitAnswer
}

/// The prompt as a modal `NSAlert` (quitting has no window to attach a sheet to).
public struct AlertQuitOperationsPrompt: QuitOperationsPrompting {
    static let listedTitles = 5

    /// Creates the prompt.
    public init() {}

    public func askAboutUnfinishedOperations(_ titles: [String]) async -> OperationsQuitAnswer {
        let alert = Self.makeAlert(titles)
        // Quit may come from the Dock while another app is in front.
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn ? .quitAnyway : .keepRunning
    }

    /// The first button is the default (Return): keeping the operations is the safe choice.
    static func makeAlert(_ titles: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "\(titles.count) file operations haven’t finished", bundle: .module)
        let consequence = String(
            localized: "Quitting cancels them. What is already done stays done, and files not yet moved stay put.",
            bundle: .module
        )
        var paragraphs = [consequence]
        var lines = titles.filter { !$0.isEmpty }.prefix(listedTitles).map { "• \($0)" }
        if !lines.isEmpty {
            if titles.count > lines.count {
                lines.append(String(localized: "…and \(titles.count - lines.count) more", bundle: .module))
            }
            paragraphs.append(lines.joined(separator: "\n"))
        }
        alert.informativeText = paragraphs.joined(separator: "\n\n")
        alert.addButton(withTitle: String(localized: "Keep Running", bundle: .module))
        alert.addButton(withTitle: String(localized: "Quit Anyway", bundle: .module)).hasDestructiveAction = true
        return alert
    }
}
