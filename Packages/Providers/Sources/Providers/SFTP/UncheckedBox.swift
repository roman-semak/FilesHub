/// Wraps a non-`Sendable` Citadel object (`SSHClient`, `SFTPFile`) so it can live inside an actor
/// and be handed to Citadel's own async methods.
///
/// `@unchecked Sendable` tells the compiler "trust me": it's safe here because every box is owned
/// by exactly one actor (``SFTPProvider`` or ``SFTPFileWriter``), which serialises all access.
struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
}
