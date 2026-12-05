import Foundation

/// TLS certificates the user chose to trust for an FTPS server (self-signed, wrong name…),
/// saved as JSON in Application Support. Fingerprints only; nothing secret.
public actor TrustedCertificateStore {
    /// A trusted certificate.
    public struct Entry: Codable, Sendable, Hashable {
        /// SHA-256 of the whole certificate, as shown to the user (`AB:CD:…`).
        public var certificateFingerprint: String
        /// curl's pin of the certificate's public key: `sha256//<base64>`.
        public var publicKeyPin: String

        /// Creates an entry.
        public init(certificateFingerprint: String, publicKeyPin: String) {
            self.certificateFingerprint = certificateFingerprint
            self.publicKeyPin = publicKeyPin
        }
    }

    private let fileURL: URL

    /// Creates a store backed by `fileURL`.
    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// The default file: `~/Library/Application Support/DualPane/trusted_certificates.json`.
    public static func defaultStore() throws -> TrustedCertificateStore {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return TrustedCertificateStore(fileURL: support.appending(path: "DualPane/trusted_certificates.json"))
    }

    /// The trusted certificate for `host:port`, if any.
    public func entry(host: String, port: Int) -> Entry? {
        load()[Self.key(host, port)]
    }

    /// Trusts `entry` for `host:port`, replacing an older one.
    public func trust(_ entry: Entry, host: String, port: Int) throws {
        var all = load()
        all[Self.key(host, port)] = entry
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(all).write(to: fileURL, options: [.atomic])
        } catch {
            throw ConnectionsError.unwritableStore(underlying: error)
        }
    }

    private func load() -> [String: Entry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        return (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
    }

    private static func key(_ host: String, _ port: Int) -> String {
        "\(host.lowercased()):\(port)"
    }
}
