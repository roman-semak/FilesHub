/// Lets the UI recognise "the user cancelled the login" in a provider's error without knowing
/// the provider (a cancelled connection isn't worth an error alert).
public protocol CancellableConnectionError: Error {
    /// `true` when the user cancelled a password, passphrase or trust prompt.
    var isCancelledByUser: Bool { get }
}
