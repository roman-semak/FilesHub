import Connections
import ConnectionsTestSupport
import Foundation
import Testing

/// Runs the same checks against any ``SecretStore``.
private func exercise(_ store: some SecretStore) async throws {
    let id = UUID()
    let password = SecretKey(profileID: id, kind: .password)
    let passphrase = SecretKey(profileID: id, kind: .passphrase)
    #expect(try await store.secret(for: password) == nil)
    try await store.setSecret("p@ss wörd", for: password)
    try await store.setSecret("phrase", for: passphrase)
    #expect(try await store.secret(for: password) == "p@ss wörd")
    try await store.setSecret("changed", for: password)
    #expect(try await store.secret(for: password) == "changed")
    try await store.removeSecret(for: password)
    try await store.removeSecret(for: password)
    #expect(try await store.secret(for: password) == nil)
    #expect(try await store.secret(for: passphrase) == "phrase")
    try await store.removeSecrets(of: id)
    #expect(try await store.secret(for: passphrase) == nil)
}

struct SecretStoreTests {
    @Test func inMemory() async throws {
        try await exercise(InMemorySecretStore())
    }

    /// Touches the real login Keychain (own throwaway service), so it is opt-in:
    /// CI runners have no unlocked login Keychain.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DUALPANE_KEYCHAIN_TESTS"] == "1"))
    func keychain() async throws {
        try await exercise(KeychainSecretStore(service: "app.dualpane.tests.\(UUID().uuidString)"))
    }
}
