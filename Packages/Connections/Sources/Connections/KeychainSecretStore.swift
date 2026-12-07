import Foundation
import Security

/// ``SecretStore`` on the login Keychain, as generic passwords:
/// service `app.dualpane.connections`, account `<profile id>/<kind>`.
///
/// The methods are `async` and not tied to an actor, so Swift runs them off the main actor.
/// That matters because a Keychain call can block while macOS shows an "allow access" prompt.
public struct KeychainSecretStore: SecretStore {
    /// The Keychain service name used by the app.
    public static let defaultService = "app.dualpane.connections"

    private let service: String
    private let label: String

    /// Creates a store. Tests pass their own `service` so they never touch the app's items.
    /// - Parameter label: the name Keychain Access shows for new items.
    public init(service: String = Self.defaultService, label: String = "DualPane connection") {
        self.service = service
        self.label = label
    }

    public func secret(for key: SecretKey) async throws -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        // SecItem's C API returns results through an untyped out-parameter (CFTypeRef?).
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return nil }
            return String(bytes: data, encoding: .utf8)
        case errSecItemNotFound:
            return nil
        default:
            throw ConnectionsError.keychain(status)
        }
    }

    public func setSecret(_ secret: String, for key: SecretKey) async throws {
        let data = Data(secret.utf8)
        let update = [kSecValueData as String: data] as CFDictionary
        let status = SecItemUpdate(baseQuery(for: key) as CFDictionary, update)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var add = baseQuery(for: key)
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = label
            // Readable only while the Mac is unlocked, and never synced to other devices.
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw ConnectionsError.keychain(addStatus) }
        default:
            throw ConnectionsError.keychain(status)
        }
    }

    public func removeSecret(for key: SecretKey) async throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ConnectionsError.keychain(status)
        }
    }

    private func baseQuery(for key: SecretKey) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.account,
        ]
    }
}
