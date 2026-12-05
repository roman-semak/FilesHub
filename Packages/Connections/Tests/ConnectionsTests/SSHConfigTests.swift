import Foundation
import Testing
@testable import Connections

struct SSHConfigTests {
    private let env = SSHConfig.Environment(home: "/Users/test", localUser: "local")

    @Test func tokens() {
        #expect(SSHConfig.tokens("  HostName  example.com # comment") == ["HostName", "example.com"])
        #expect(SSHConfig.tokens("Port=2222") == ["Port", "2222"])
        #expect(SSHConfig.tokens(#"IdentityFile "~/My Keys/id""#) == ["IdentityFile", "~/My Keys/id"])
        #expect(SSHConfig.tokens("# only comment").isEmpty)
    }

    @Test func firstValueWinsAndIdentitiesAccumulate() {
        let config = SSHConfig(text: """
        Host prod
            HostName 10.0.0.5
            User deploy
            Port 2222
            IdentityFile ~/.ssh/prod
            IdentitiesOnly yes

        Host *
            User fallback
            Port 22
            IdentityFile ~/.ssh/id_%u_%h
        """)
        let prod = config.resolve("prod", environment: env)
        #expect(prod.hostName == "10.0.0.5")
        #expect(prod.user == "deploy")
        #expect(prod.port == 2222)
        #expect(prod.identitiesOnly)
        #expect(prod.identityFiles == ["/Users/test/.ssh/prod", "/Users/test/.ssh/id_local_10.0.0.5"])

        let other = config.resolve("other.example", environment: env)
        #expect(other.hostName == "other.example")
        #expect(other.user == "fallback")
        #expect(other.port == 22)
        #expect(!other.identitiesOnly)
    }

    @Test func patternsWildcardsAndNegation() {
        let config = SSHConfig(text: """
        Host *.example.com !db.example.com
            User web
        Host db?.example.com
            User data
        """)
        #expect(config.resolve("a.example.com", environment: env).user == "web")
        #expect(config.resolve("db.example.com", environment: env).user == nil)
        #expect(config.resolve("db1.example.com", environment: env).user == "web")
        #expect(config.resolve("DB2.EXAMPLE.COM", environment: env).user == "web")
        #expect(config.resolve("example.com", environment: env).user == nil)
    }

    @Test func globalSettingsBeforeAnyHostApplyEverywhere() {
        let config = SSHConfig(text: "User early\nHost x\n  User late\n")
        #expect(config.resolve("x", environment: env).user == "early")
    }

    @Test func matchBlocksAreIgnoredAndUnknownKeywordsSkipped() {
        let config = SSHConfig(text: """
        Match host x exec "true"
            User fromMatch
        Host x
            ProxyJump bastion
            ForwardAgent yes
            User real
        """)
        #expect(config.resolve("x", environment: env).user == "real")
    }

    @Test func includeIsExpandedInPlace() {
        var asked: [String] = []
        let config = SSHConfig(text: "Include conf.d/*\nHost y\n  User main\n") { argument in
            asked.append(argument)
            return ["Host y\n  User included\n  Port 2200\n"]
        }
        #expect(asked == ["conf.d/*"])
        let resolved = config.resolve("y", environment: env)
        #expect(resolved.user == "included")
        #expect(resolved.port == 2200)
    }

    @Test func includeRecursionIsBounded() {
        let config = SSHConfig(text: "Include self\n") { _ in ["Include self\nHost z\n  User u\n"] }
        #expect(config.resolve("z", environment: env).user == "u")
    }

    @Test func percentAndTildeExpansion() {
        #expect(SSHConfig.expand("~", host: "h", user: nil, env) == "/Users/test")
        #expect(SSHConfig.expand("%d/k_%r@%h%%", host: "h", user: "r", env) == "/Users/test/k_r@h%")
        #expect(SSHConfig.expand("~other/x", host: "h", user: nil, env) == "~other/x")
        #expect(SSHConfig.expand("100%", host: "h", user: nil, env) == "100%")
    }

    @Test func loadReadsFilesAndGlobIncludes() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "dp-sshconfig-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let ssh = home.appending(path: ".ssh/conf.d")
        try FileManager.default.createDirectory(at: ssh, withIntermediateDirectories: true)
        try "Include conf.d/*.conf\nHost a\n  User fromMain\n".write(
            to: home.appending(path: ".ssh/config"), atomically: true, encoding: .utf8
        )
        try "Host a\n  User fromInclude\n".write(to: ssh.appending(path: "1.conf"), atomically: true, encoding: .utf8)
        try "Host a\n  User ignored\n".write(to: ssh.appending(path: "note.txt"), atomically: true, encoding: .utf8)
        let environment = SSHConfig.Environment(home: home.path, localUser: "me")
        #expect(SSHConfig.load(environment: environment).resolve("a", environment: environment).user == "fromInclude")
    }
}
