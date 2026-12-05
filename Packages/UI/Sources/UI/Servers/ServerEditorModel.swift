import Connections
import Foundation
import Observation

/// State and rules of the server editor: which fields a kind shows, validation, the typed secret,
/// "Test Connection" and cloud sign-in. The view only lays the fields out, so all of this is testable.
@MainActor
@Observable
final class ServerEditorModel {
    /// A field of the form.
    enum Field: Hashable, CaseIterable {
        case host, port, share
        case endpoint, region, bucket, pathStyle
        case user, authMethod, password, secretAccessKey
        case signIn
        case startPath
    }

    /// Result of "Test Connection".
    enum TestState: Equatable {
        case idle, running, succeeded
        case failed(String)
    }

    /// Sign-in state of a cloud profile.
    enum SignInState: Equatable {
        case checking, signedOut, signingIn, signedIn
        case failed(String)
    }

    /// The profile as typed. Fields of other kinds stay here while the user flips the picker,
    /// and are dropped by ``profile``.
    var draft: ConnectionProfile
    /// The port as typed; a non-number is refused rather than silently ignored.
    var portText: String
    /// Password or secret access key typed in the form. Goes to the Keychain only, never to the profile.
    var secret = ""
    /// Whether the Keychain already holds the secret (the field then says so instead of "ask").
    private(set) var hasSavedSecret = false
    private(set) var testState: TestState = .idle
    /// Set here and by the sign-in extension (another file, so not `private(set)`).
    var signInState: SignInState = .checking
    /// Why saving failed, if it did.
    private(set) var saveError: String?
    /// A new server (not saved yet).
    let isNew: Bool

    @ObservationIgnored let servers: ServersModel
    /// The kind the server was saved with, offered even if this build can't connect to it any more.
    @ObservationIgnored private let savedKind: ConnectionKind?

    init(servers: ServersModel, profile: ConnectionProfile, isNew: Bool) {
        self.servers = servers
        self.isNew = isNew
        draft = profile
        portText = profile.port.map(String.init) ?? ""
        savedKind = isNew ? nil : profile.kind
    }

    // MARK: Fields

    /// The kinds in the protocol picker: those this build supports, plus the saved one.
    var kinds: [ConnectionKind] {
        let offered = servers.newServerKinds
        guard let savedKind, !offered.contains(savedKind) else { return offered }
        return offered + [savedKind]
    }

    /// The fields shown for the draft's kind and login, in form order.
    var fields: [Field] {
        Self.fields(
            for: draft.kind,
            auth: draft.kind.supportedAuth.contains(draft.auth.kind)
                ? draft.auth.kind : draft.kind.defaultAuth.kind
        )
    }

    /// The fields of a kind. Cloud services only sign in; S3 has an endpoint instead of a host.
    static func fields(for kind: ConnectionKind, auth: AuthMethod.Kind) -> [Field] {
        let login: [Field] = auth == .password ? [.user, .password] : [.user]
        return switch kind {
        case .sftp: [.host, .port, .user, .authMethod] + (auth == .password ? [.password] : []) + [.startPath]
        case .ftp, .ftps, .ftpsImplicit, .webdav, .webdavs: [.host, .port] + login + [.startPath]
        case .smb: [.host, .share] + login + [.startPath]
        case .s3: [.endpoint, .region, .bucket, .pathStyle, .user, .secretAccessKey, .startPath]
        case .googleDrive, .dropbox: [.signIn, .startPath]
        }
    }

    /// Whether the form shows `field`.
    func shows(_ field: Field) -> Bool {
        fields.contains(field)
    }

    /// Changes the protocol, switching to its default login if the current one doesn't apply.
    func setKind(_ kind: ConnectionKind) {
        draft.kind = kind
        if !kind.supportedAuth.contains(draft.auth.kind) {
            draft.auth = kind.defaultAuth
        }
        testState = .idle
    }

    /// `true` for a saved cloud server whose service this build has no client id for.
    var isUnconfiguredCloud: Bool {
        draft.kind.isCloud && !servers.isConfigured(draft.kind)
    }

    // MARK: Validation

    /// The profile to save: trimmed, defaults filled in, and fields of other kinds dropped
    /// (so a host typed before switching to Dropbox doesn't end up in the file).
    var profile: ConnectionProfile {
        var profile = draft
        let trim = { (text: String?) in
            text.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        if !profile.kind.supportedAuth.contains(profile.auth.kind) {
            profile.auth = profile.kind.defaultAuth
        }
        let shown = Set(Self.fields(for: profile.kind, auth: profile.auth.kind))
        profile.host = shown.contains(.host) ? trim(profile.host) ?? "" : ""
        profile.port = shown.contains(.port) ? Int(portText) : nil
        profile.share = shown.contains(.share) ? trim(profile.share) : nil
        profile.endpoint = shown.contains(.endpoint) ? trim(profile.endpoint) : nil
        profile.region = shown.contains(.region) ? trim(profile.region) : nil
        profile.bucket = shown.contains(.bucket) ? trim(profile.bucket) : nil
        profile.pathStyle = shown.contains(.pathStyle) && profile.pathStyle
        // A cloud profile's `user` is the account name, set by the service, not typed: keep a saved
        // one, but never carry a user name over from another protocol.
        let keepsAccount = profile.kind.isCloud && profile.kind == savedKind
        profile.user = shown.contains(.user) ? trim(profile.user) : keepsAccount ? profile.user : nil
        profile.startPath = trim(profile.startPath)
        profile.name = trim(profile.name) ?? Self.defaultName(for: profile)
        return profile
    }

    /// The name of a server the user didn't name: the host, or the service.
    private static func defaultName(for profile: ConnectionProfile) -> String {
        if !profile.host.isEmpty {
            return profile.host
        }
        if profile.kind == .s3, let bucket = profile.bucket {
            return bucket
        }
        return profile.kind.serviceName
    }

    /// Why the form can't be saved yet, already localised. Empty when it can.
    var problems: [String] {
        var problems: [String] = []
        if !portText.isEmpty, Int(portText) == nil, shows(.port) {
            problems.append(String(localized: "The port must be a number.", bundle: .module))
        }
        problems += profile.issues.compactMap(\.errorDescription)
        return problems
    }

    /// Whether "Save" is enabled.
    var canSave: Bool {
        problems.isEmpty
    }

    /// Whether "Test Connection" is enabled.
    var canTest: Bool {
        canSave && testState != .running && !isUnconfiguredCloud
    }

    // MARK: Actions

    /// Reads what the Keychain already has for the draft (saved secret, cloud sign-in).
    func refreshSavedState() async {
        let profile = profile
        hasSavedSecret = isNew ? false : await servers.hasSavedSecret(for: profile)
        guard profile.kind.isCloud else { return }
        signInState = .checking
        signInState = await servers.isSignedIn(profile) ? .signedIn : .signedOut
    }

    /// Checks the settings. A typed secret is saved first, because the connection reads it from the
    /// Keychain; ``cancel()`` forgets it again for a server that is never saved.
    func test() async {
        testState = .running
        let profile = profile
        do {
            try await storeTypedSecret(for: profile)
            try await servers.test(profile)
            testState = .succeeded
        } catch {
            testState = .failed(Self.message(for: error))
        }
    }

    /// Saves the profile and the typed secret. Returns `false` (with ``saveError``) on failure.
    func save() async -> Bool {
        let profile = profile
        do {
            try await storeTypedSecret(for: profile)
            try await servers.save(profile)
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    /// Leaves the editor without saving. A new server leaves nothing behind in the Keychain.
    func cancel() async {
        if isNew {
            await servers.discardUnsaved(draft.id)
        }
    }

    private func storeTypedSecret(for profile: ConnectionProfile) async throws {
        guard !secret.isEmpty else { return }
        try await servers.storeSecret(secret, for: profile)
        hasSavedSecret = true
    }

    /// An error's description and reason, for the status line.
    static func message(for error: any Error) -> String {
        let localized = error as? LocalizedError
        return [localized?.errorDescription ?? error.localizedDescription, localized?.failureReason]
            .compactMap(\.self).joined(separator: " ")
    }
}
