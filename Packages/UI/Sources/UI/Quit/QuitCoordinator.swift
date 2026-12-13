import os

/// What happens between ⌘Q and the app going away.
///
/// The questions that can cancel the quit without losing anything come first (unsaved editors,
/// then remote edits). Operations are asked about last, so they are only cancelled once nothing
/// else can stop the quit. Disks are unmounted after that: an operation may be using one.
@MainActor
public struct QuitCoordinator {
    /// How long a cancelled operation may take to clean up before the app quits regardless.
    public static let cleanupTimeout: Duration = .seconds(10)

    private let operations: OperationsRegistry
    private let prompt: any QuitOperationsPrompting
    private let timeout: Duration

    /// - Parameters:
    ///   - operations: the operations of all windows.
    ///   - prompt: asks whether to interrupt them.
    ///   - timeout: upper bound for their cleanup.
    public init(
        operations: OperationsRegistry,
        prompt: any QuitOperationsPrompting = AlertQuitOperationsPrompt(),
        timeout: Duration = QuitCoordinator.cleanupTimeout
    ) {
        self.operations = operations
        self.prompt = prompt
        self.timeout = timeout
    }

    /// Runs the checks in order.
    ///
    /// - Parameters:
    ///   - reviewEditors: returns `false` if the user cancelled.
    ///   - reviewRemoteEdits: returns `false` if the user cancelled.
    ///   - unmount: last cleanup, run only when the app is going to quit.
    /// - Returns: whether the app may quit.
    public func prepareToQuit(
        reviewEditors: @MainActor () async -> Bool,
        reviewRemoteEdits: @MainActor () async -> Bool,
        unmount: @MainActor () async -> Void
    ) async -> Bool {
        guard await reviewEditors(), await reviewRemoteEdits(), await stopOperations() else { return false }
        await unmount()
        return true
    }

    /// Asks if operations are unfinished. Returns `false` to keep the app (and them) running;
    /// otherwise cancels them and waits for their cleanup.
    private func stopOperations() async -> Bool {
        let titles = await operations.unfinishedTitles()
        if !titles.isEmpty, await prompt.askAboutUnfinishedOperations(titles) == .keepRunning {
            return false
        }
        // Also with nothing running: nothing new may start while the disks are unmounted.
        if await !operations.shutDown(timeout: timeout) {
            Logger.operationsUI.error("Quitting although operations have not finished cleaning up")
        }
        return true
    }
}
