import Core
import Foundation

/// A saved server. Contains no secrets, so it can be written to disk and shown in the UI as is.
public struct ConnectionProfile: Sendable, Codable, Hashable, Identifiable {
    /// Stable id. Also the Keychain account for this profile's secrets.
    public var id: UUID
    /// Name shown in the sidebar.
    public var name: String
    /// Protocol.
    public var kind: ConnectionKind
    /// Host name or IP address. For SFTP it may be an alias from `~/.ssh/config`.
    public var host: String
    /// Port, or `nil` for the protocol's default.
    public var port: Int?
    /// User name. `nil` for SFTP means "from ssh config, else the local user"; for FTP, anonymous.
    public var user: String?
    /// How to log in.
    public var auth: AuthMethod
    /// Folder to open after connecting, or `nil` for the server's start folder.
    public var startPath: String?

    /// Creates a profile.
    public init(
        id: UUID = UUID(),
        name: String,
        kind: ConnectionKind,
        host: String,
        port: Int? = nil,
        user: String? = nil,
        auth: AuthMethod = .password,
        startPath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.host = host
        self.port = port
        self.user = user
        self.auth = auth
        self.startPath = startPath
    }

    /// Port actually used.
    public var effectivePort: Int {
        port ?? kind.defaultPort
    }

    /// Provider id for this profile, e.g. `sftp:6F1C…`. Contains no host, user or secret,
    /// so it is safe to log and to persist in history.
    public var providerID: ProviderID {
        ProviderID("\(kind.rawValue):\(id.uuidString)")
    }

    /// Address shown to the user, e.g. `sftp://roman@example.com:2222`. Never includes a password.
    public var displayAddress: String {
        let userPart = user.map { "\($0)@" } ?? ""
        let portPart = port.map { ":\($0)" } ?? ""
        let host = host.contains(":") ? "[\(host)]" : host
        return "\(kind.scheme)://\(userPart)\(host)\(portPart)"
    }
}
