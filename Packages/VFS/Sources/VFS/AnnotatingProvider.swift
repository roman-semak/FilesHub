import Core

/// A note a provider attaches to a listed item, e.g. a warning about a provider quirk the user
/// should know before acting on it. Advisory only: nothing in an operation depends on it.
public struct ItemAnnotation: Hashable, Sendable {
    /// How the UI presents the note.
    public enum Severity: Hashable, Sendable {
        /// Something worth knowing.
        case info
        /// Something that may surprise the user (shown with a warning triangle).
        case warning
    }

    /// How the note is presented.
    public let severity: Severity
    /// Localized, user-visible text: shown as a tooltip and read by VoiceOver.
    public let message: String

    /// Creates a note.
    public init(_ severity: Severity, _ message: String) {
        self.severity = severity
        self.message = message
    }
}

/// A provider that can attach notes to items it listed. Advertised with
/// ``ProviderCapabilities/annotations`` (see ADR 0014).
///
/// It is a separate, optional protocol (like ``TrashingProvider``), so `FileItem` stays a plain
/// value and providers without notes cost nothing: the UI never asks them.
public protocol AnnotatingProvider: FileSystemProvider {
    /// Notes for those of `items` that have one, keyed by path. Items without a note are left out,
    /// so the answer is usually empty.
    ///
    /// Must be cheap: it is called with whole listings (100k items) after they load. It should
    /// answer from what the provider already knows about the listed folders and never send
    /// requests. It does not throw: a note that can't be worked out is simply missing.
    func annotations(for items: [FileItem]) async -> [VFSPath: ItemAnnotation]
}
