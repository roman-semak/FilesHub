import Foundation

/// Asks the user for the password of an encrypted archive. The archive provider calls it while
/// opening; the UI implements it with the same sheet as connection passwords (``AuthPrompter``).
///
/// The answer's ``SecretAnswer/remember`` asks to keep the password in the Keychain; otherwise it
/// lives only in memory while the archive is open.
public protocol ArchivePasswordPrompter: Sendable {
    /// Asks for the password of the archive named `archiveName`. `nil` means the user cancelled.
    /// `failedBefore` is true when the previous password was wrong.
    func archivePassword(for archiveName: String, failedBefore: Bool) async -> SecretAnswer?
}
