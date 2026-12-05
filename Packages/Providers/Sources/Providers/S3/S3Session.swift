import Connections
import Core
import Foundation
import os
import SotoS3
import VFS

/// A signed-in S3 client. `AWSClient` must be shut down before it is released, so the
/// session owns it and ``shutdown()`` is called on disconnect.
final class S3Session: Sendable {
    let client: AWSClient
    let s3: S3

    init(profile: ConnectionProfile, keyID: String, secret: String) {
        // The shared HTTP client keeps connections alive across requests; logging stays off
        // (Soto would log URLs with bucket and key names).
        client = AWSClient(credentialProvider: .static(accessKeyId: keyID, secretAccessKey: secret))
        var options: AWSServiceConfig.Options = []
        if profile.endpoint != nil, !profile.pathStyle {
            // Soto uses path-style for custom endpoints unless told otherwise.
            options.insert(.s3ForceVirtualHost)
        }
        s3 = S3(
            client: client,
            region: Region(rawValue: profile.region ?? "us-east-1"),
            endpoint: profile.endpoint,
            options: options
        )
    }

    func shutdown() async {
        try? await client.shutdown()
    }

    /// Blocking shutdown for `deinit`, which can't await. With static credentials and the shared
    /// HTTP client there is nothing to wait for, so it returns at once.
    func shutdownNow() {
        try? client.syncShutdown()
    }
}

/// Logs in: secret from the Keychain, else asked; a rejected secret is asked again (3 tries).
struct S3Login {
    private static let logger = os.Logger(subsystem: "app.dualpane", category: "s3")
    private static let maxPrompts = 3

    let profile: ConnectionProfile
    let context: S3ConnectionContext

    func run() async throws -> S3Session {
        let keyID = profile.user ?? ""
        let secretKey = SecretKey(profileID: profile.id, kind: .secretAccessKey)
        var secret = try? await context.secrets.secret(for: secretKey)
        var typed: SecretAnswer?
        var failedBefore = false
        for _ in 0 ... Self.maxPrompts {
            if secret == nil {
                guard let answer = await context.prompter.password(for: profile, failedBefore: failedBefore) else {
                    throw RemoteError.cancelledByUser
                }
                typed = answer
                secret = answer.secret
            }
            let session = S3Session(profile: profile, keyID: keyID, secret: secret ?? "")
            do {
                try await probe(session)
                if let typed, typed.remember {
                    try? await context.secrets.setSecret(typed.secret, for: secretKey)
                }
                return session
            } catch {
                await session.shutdown()
                guard S3Errors.isAuthenticationFailure(error) else { throw S3Errors.connectionError(error) }
                Self.logger.notice("S3 rejected the access key; asking again")
                secret = nil
                failedBefore = true
            }
        }
        throw RemoteError.authenticationFailed
    }

    /// One cheap request that needs valid credentials.
    private func probe(_ session: S3Session) async throws {
        if let bucket = profile.bucket {
            _ = try await session.s3.listObjectsV2(.init(bucket: bucket, maxKeys: 1))
        } else {
            _ = try await session.s3.listBuckets(.init())
        }
    }
}

/// Maps Soto errors to VFS and remote errors. Never includes keys or secrets.
enum S3Errors {
    static func isAuthenticationFailure(_ error: any Error) -> Bool {
        guard let aws = error as? any AWSErrorType else { return false }
        return ["InvalidAccessKeyId", "SignatureDoesNotMatch", "InvalidToken"].contains(aws.errorCode)
    }

    static func isNotFound(_ error: any Error) -> Bool {
        guard let aws = error as? any AWSErrorType else { return false }
        return ["NoSuchKey", "NotFound", "NoSuchBucket"].contains(aws.errorCode)
            || aws.context?.responseCode == .notFound
    }

    /// An error while connecting.
    static func connectionError(_ error: any Error) -> any Error {
        if error is CancellationError || error is RemoteError {
            return error
        }
        if let aws = error as? any AWSErrorType {
            if aws.errorCode == "AccessDenied" {
                return RemoteError.authenticationFailed
            }
            return RemoteError.serverFailure(aws.message ?? aws.errorCode)
        }
        return RemoteError.unreachable(error.localizedDescription)
    }

    /// An error of a file operation on `path`.
    static func vfs(_ error: any Error, _ path: VFSPath) -> any Error {
        switch error {
        case is VFSError, is CancellationError:
            return error
        case let remote as RemoteError:
            return VFSError.underlying(path: path, error: remote)
        default:
            break
        }
        guard let aws = error as? any AWSErrorType else {
            return VFSError.underlying(path: path, error: RemoteError.connectionLost)
        }
        if isNotFound(error) {
            return VFSError.notFound(path)
        }
        if isAuthenticationFailure(error) {
            return VFSError.underlying(path: path, error: RemoteError.authenticationFailed)
        }
        if aws.errorCode == "AccessDenied" || aws.context?.responseCode == .forbidden {
            return VFSError.permissionDenied(path)
        }
        return VFSError.underlying(path: path, error: RemoteError.serverFailure(aws.message ?? aws.errorCode))
    }
}
