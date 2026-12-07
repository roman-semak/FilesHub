import AppKit
import Features

/// Shows the outcome of an update check to the user. A protocol so tests can capture outcomes
/// instead of opening a modal alert.
@MainActor
protocol UpdateResultPresenting {
    /// Presents the outcome of one check.
    func present(_ outcome: Result<UpdateCheckResult, any Error>)
}

/// Presents update outcomes as a standard macOS alert.
@MainActor
struct UpdateAlertPresenter: UpdateResultPresenting {
    func present(_ outcome: Result<UpdateCheckResult, any Error>) {
        switch outcome {
        case let .success(.upToDate(current)):
            showUpToDate(current: current)
        case let .success(.available(current, release)):
            showAvailable(current: current, release: release)
        case let .failure(error):
            showFailure(error)
        }
    }

    private func showUpToDate(current: String) {
        let alert = NSAlert()
        alert.messageText = String(localized: "You’re up to date")
        alert.informativeText = String(localized: "DualPane \(current) is the newest version.")
        alert.runModal()
    }

    private func showAvailable(current: String, release: GitHubRelease) {
        let alert = NSAlert()
        let version = release.tagName.hasPrefix("v") ? String(release.tagName.dropFirst()) : release.tagName
        alert.messageText = String(localized: "DualPane \(version) is available")
        var text = String(localized: "You have version \(current).")
        let notes = release.notesExcerpt()
        if !notes.isEmpty {
            text += "\n\n" + notes
        }
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "Open Download Page"))
        alert.addButton(withTitle: String(localized: "Later"))
        // The first button added is the default one; it returns `.alertFirstButtonReturn`.
        // Only ever open web pages, whatever the API sent.
        if alert.runModal() == .alertFirstButtonReturn, release.htmlURL.scheme == "https" {
            NSWorkspace.shared.open(release.htmlURL)
        }
    }

    private func showFailure(_ error: any Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Couldn’t check for updates")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
