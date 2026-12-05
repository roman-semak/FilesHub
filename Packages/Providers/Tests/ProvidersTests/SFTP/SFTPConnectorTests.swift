import Citadel
import Connections
import ConnectionsTestSupport
import Core
import Foundation
import Testing
@testable import Providers

struct SFTPConnectorTests {
    private let environment = SSHConfig.Environment(home: "/nonexistent-home", localUser: "me")

    private func context(_ config: String) -> SFTPConnectionContext {
        SFTPConnectionContext(
            secrets: InMemorySecretStore(),
            prompter: ScriptedPrompter(),
            hostKeys: TrustedHostKeyStore(fileURL: URL(filePath: "/nonexistent/kh"), systemFiles: []),
            sshConfig: SSHConfig(text: config),
            environment: environment
        )
    }

    @Test func sshConfigFillsWhatTheProfileLeavesOut() {
        let config = "Host prod\n  HostName 10.0.0.9\n  User deploy\n  Port 2200\n  IdentityFile ~/.ssh/prod\n"
        let fromConfig = SFTPConnector.target(
            for: ConnectionProfile(name: "p", kind: .sftp, host: "prod", auth: .password), context: context(config)
        )
        #expect(fromConfig == .init(host: "10.0.0.9", port: 2200, user: "deploy", steps: [.password]))

        let overridden = SFTPConnector.target(
            for: ConnectionProfile(
                name: "p", kind: .sftp, host: "prod", port: 22, user: "root", auth: .privateKey(path: "~/k_%h")
            ),
            context: context(config)
        )
        #expect(overridden == .init(
            host: "10.0.0.9", port: 22, user: "root",
            steps: [.key(path: "/nonexistent-home/k_10.0.0.9", explicit: true), .password]
        ))
    }

    @Test func unknownHostDefaultsToLocalUserAndPort22() {
        let target = SFTPConnector.target(
            for: ConnectionProfile(name: "p", kind: .sftp, host: "example.org", auth: .sshConfig), context: context("")
        )
        // Default key files don't exist in the fake home, so only the password is left.
        #expect(target == .init(host: "example.org", port: 22, user: "me", steps: [.password]))
    }

    @Test func fileItemFromAttributes() throws {
        let path = try VFSPath("/a")
        var attributes = SFTPFileAttributes(size: 42)
        attributes.permissions = 0o100644
        let file = FileItem(path: path, sftp: attributes)
        #expect(file.kind == .file && file.size == 42 && file.permissions == 0o644)
        attributes.permissions = 0o040755
        #expect(FileItem(path: path, sftp: attributes).kind == .directory)
        #expect(FileItem(path: path, sftp: attributes).size == nil)
        attributes.permissions = 0o120777
        #expect(FileItem(path: path, sftp: attributes).kind == .symlink)
    }
}
