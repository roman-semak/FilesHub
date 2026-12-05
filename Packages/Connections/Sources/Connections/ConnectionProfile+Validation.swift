import Foundation

/// Something that stops a profile from being saved or connected.
public enum ProfileIssue: Sendable, Hashable, LocalizedError {
    /// The kind needs a server name and there is none.
    case missingHost
    /// The port is outside 1…65535.
    case invalidPort
    /// The login method doesn't exist for this protocol (e.g. a key file for FTP).
    case unsupportedAuth
    /// "Key file" was chosen but no file was picked.
    case missingKeyFile
    /// S3 needs an access key id.
    case missingAccessKeyID
    /// The S3 endpoint isn't an `http`/`https` URL with a host, or has a user name or password in it.
    case invalidEndpoint
    /// The bucket name breaks S3's naming rules.
    case invalidBucket
    /// SMB needs a share name.
    case missingShare

    public var errorDescription: String? {
        switch self {
        case .missingHost: String(localized: "Enter the server name.", bundle: .module)
        case .invalidPort: String(localized: "The port must be between 1 and 65535.", bundle: .module)
        case .unsupportedAuth: String(localized: "This protocol can’t log in that way.", bundle: .module)
        case .missingKeyFile: String(localized: "Choose a key file.", bundle: .module)
        case .missingAccessKeyID: String(localized: "Enter the access key ID.", bundle: .module)
        case .invalidEndpoint:
            String(
                localized: "The endpoint must be an http:// or https:// address without a password.",
                bundle: .module
            )
        case .invalidBucket: String(localized: "This isn’t a valid bucket name.", bundle: .module)
        case .missingShare: String(localized: "Enter the share name.", bundle: .module)
        }
    }
}

public extension ConnectionProfile {
    /// What's wrong with this profile for its kind; empty when it can be saved.
    var issues: [ProfileIssue] {
        var issues: [ProfileIssue] = []
        if kind.needsHost, host.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(.missingHost)
        }
        if let port, !(1 ... 65535).contains(port) {
            issues.append(.invalidPort)
        }
        if !kind.supportedAuth.contains(auth.kind) {
            issues.append(.unsupportedAuth)
        }
        if case let .privateKey(path) = auth, path.isEmpty {
            issues.append(.missingKeyFile)
        }
        switch kind {
        case .s3:
            issues += s3Issues
        case .smb:
            if share?.trimmingCharacters(in: .whitespaces).isEmpty ?? true {
                issues.append(.missingShare)
            }
        case .sftp, .ftp, .ftps, .ftpsImplicit, .webdav, .webdavs, .googleDrive, .dropbox:
            break
        }
        return issues
    }

    private var s3Issues: [ProfileIssue] {
        var issues: [ProfileIssue] = []
        if auth == .accessKey, user?.isEmpty ?? true {
            issues.append(.missingAccessKeyID)
        }
        if let endpoint, !Self.isValidEndpoint(endpoint) {
            issues.append(.invalidEndpoint)
        }
        if let bucket, !Self.isValidBucket(bucket) {
            issues.append(.invalidBucket)
        }
        return issues
    }

    private static func isValidEndpoint(_ text: String) -> Bool {
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return false }
        // Credentials in the URL would end up in the JSON file; they belong in the Keychain.
        return components.user == nil && components.password == nil
    }

    /// S3 bucket naming rules: 3–63 characters, lowercase letters, digits, dots and hyphens,
    /// starting and ending with a letter or digit.
    private static func isValidBucket(_ name: String) -> Bool {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard (3 ... 63).contains(name.count), name.allSatisfy(allowed.contains),
              let first = name.first, let last = name.last
        else { return false }
        return first.isLetter || first.isNumber ? last.isLetter || last.isNumber : false
    }
}
