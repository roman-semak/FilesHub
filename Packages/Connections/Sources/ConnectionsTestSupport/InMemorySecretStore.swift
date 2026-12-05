import Connections
import Foundation

/// A ``SecretStore`` in memory, for tests and previews.
public actor InMemorySecretStore: SecretStore {
    private var secrets: [SecretKey: String]

    /// Creates a store with optional initial contents.
    public init(_ secrets: [SecretKey: String] = [:]) {
        self.secrets = secrets
    }

    public func secret(for key: SecretKey) async throws -> String? {
        secrets[key]
    }

    public func setSecret(_ secret: String, for key: SecretKey) async throws {
        secrets[key] = secret
    }

    public func removeSecret(for key: SecretKey) async throws {
        secrets[key] = nil
    }

    /// Everything stored, for assertions.
    public var all: [SecretKey: String] {
        secrets
    }
}
