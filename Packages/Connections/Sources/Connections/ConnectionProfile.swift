import Core
import Foundation

/// A saved server. Contains no secrets, so it can be written to disk and shown in the UI as is.
public struct ConnectionProfile: Sendable, Hashable, Identifiable {
    /// Stable id. Also the Keychain account for this profile's secrets.
    public var id: UUID
    /// Name shown in the sidebar.
    public var name: String
    /// Protocol.
    public var kind: ConnectionKind
    /// Host name or IP address. For SFTP it may be an alias from `~/.ssh/config`.
    /// Empty for kinds that don't need one (see ``ConnectionKind/needsHost``).
    public var host: String
    /// Port, or `nil` for the protocol's default.
    public var port: Int?
    /// User name. `nil` for SFTP means "from ssh config, else the local user"; for FTP, anonymous.
    /// For S3 it is the access key id; for clouds, the signed-in account (display only).
    public var user: String?
    /// How to log in.
    public var auth: AuthMethod
    /// Folder to open after connecting, or `nil` for the server's start folder.
    public var startPath: String?

    // MARK: S3 (ADR 0010)

    /// Endpoint URL of an S3-compatible service, e.g. `https://minio.local:9000`. `nil` means AWS.
    public var endpoint: String?
    /// Region, e.g. `eu-central-1`. `nil` means `us-east-1` (and is fine for most non-AWS services).
    public var region: String?
    /// The only bucket to show, or `nil` to show every bucket as a root folder.
    public var bucket: String?
    /// Path-style addressing (`endpoint/bucket/key`) instead of `bucket.endpoint/key`.
    /// MinIO and most self-hosted services need it.
    public var pathStyle: Bool

    // MARK: SMB (ADR 0012)

    /// Share name on the server, e.g. `Public` in `smb://nas/Public`.
    public var share: String?

    /// Creates a profile.
    public init(
        id: UUID = UUID(),
        name: String,
        kind: ConnectionKind,
        host: String,
        port: Int? = nil,
        user: String? = nil,
        auth: AuthMethod = .password,
        startPath: String? = nil,
        endpoint: String? = nil,
        region: String? = nil,
        bucket: String? = nil,
        pathStyle: Bool = false,
        share: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.host = host
        self.port = port
        self.user = user
        self.auth = auth
        self.startPath = startPath
        self.endpoint = endpoint
        self.region = region
        self.bucket = bucket
        self.pathStyle = pathStyle
        self.share = share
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

    /// Address shown to the user, e.g. `sftp://roman@example.com:2222`. Never includes a secret.
    public var displayAddress: String {
        switch kind {
        case .s3:
            let service = endpoint.flatMap { URL(string: $0)?.host() } ?? "s3.amazonaws.com"
            return "s3://\(service)" + (bucket.map { "/\($0)" } ?? "")
        case .googleDrive, .dropbox:
            return "\(kind.scheme)://" + (user ?? "")
        case .sftp, .ftp, .ftps, .ftpsImplicit, .webdav, .webdavs, .smb:
            let userPart = user.map { "\($0)@" } ?? ""
            let portPart = port.map { ":\($0)" } ?? ""
            let host = host.contains(":") ? "[\(host)]" : host
            let sharePart = kind == .smb ? (share.map { "/\($0)" } ?? "") : ""
            return "\(kind.scheme)://\(userPart)\(host)\(portPart)\(sharePart)"
        }
    }
}

extension ConnectionProfile: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, kind, host, port, user, auth, startPath, endpoint, region, bucket, pathStyle, share
    }

    /// Decodes a profile. Fields added in version 2 of the store are optional, so version 1
    /// files decode as they are.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decode(ConnectionKind.self, forKey: .kind)
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try container.decodeIfPresent(Int.self, forKey: .port)
        user = try container.decodeIfPresent(String.self, forKey: .user)
        auth = try container.decodeIfPresent(AuthMethod.self, forKey: .auth) ?? kind.defaultAuth
        startPath = try container.decodeIfPresent(String.self, forKey: .startPath)
        endpoint = try container.decodeIfPresent(String.self, forKey: .endpoint)
        region = try container.decodeIfPresent(String.self, forKey: .region)
        bucket = try container.decodeIfPresent(String.self, forKey: .bucket)
        pathStyle = try container.decodeIfPresent(Bool.self, forKey: .pathStyle) ?? false
        share = try container.decodeIfPresent(String.self, forKey: .share)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(kind, forKey: .kind)
        try container.encode(host, forKey: .host)
        try container.encodeIfPresent(port, forKey: .port)
        try container.encodeIfPresent(user, forKey: .user)
        try container.encode(auth, forKey: .auth)
        try container.encodeIfPresent(startPath, forKey: .startPath)
        try container.encodeIfPresent(endpoint, forKey: .endpoint)
        try container.encodeIfPresent(region, forKey: .region)
        try container.encodeIfPresent(bucket, forKey: .bucket)
        // Only S3 uses it; leaving it out elsewhere keeps the file readable.
        if pathStyle {
            try container.encode(pathStyle, forKey: .pathStyle)
        }
        try container.encodeIfPresent(share, forKey: .share)
    }
}
