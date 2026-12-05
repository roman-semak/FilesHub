import Foundation
import Testing
@testable import Connections

struct CertificateTests {
    private func shell(_ command: String) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let output = String(bytes: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test(arguments: ["rsa:2048", "ec -pkeyopt ec_paramgen_curve:prime256v1"])
    func pinAndFingerprintMatchOpenSSL(_ keySpec: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "dp-cert-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cert = folder.appending(path: "c.crt").path
        let key = folder.appending(path: "c.key").path
        let algorithm = "-newkey \(keySpec)"
        _ = try shell("openssl req -x509 \(algorithm) -nodes -days 2 -subj /CN=test -keyout '\(key)' -out '\(cert)'")
        let der = try Data(base64Encoded: shell("openssl x509 -in '\(cert)' -outform der | base64"))
        let expectedPin = try shell(
            "openssl x509 -in '\(cert)' -pubkey -noout | openssl pkey -pubin -outform der"
                + " | openssl dgst -sha256 -binary | base64"
        )
        let expectedFingerprint = try shell("openssl x509 -in '\(cert)' -noout -fingerprint -sha256")
            .components(separatedBy: "=").last
        let certificate = try #require(der.flatMap(X509Certificate.init(der:)))
        #expect(certificate.publicKeyPin == "sha256//\(expectedPin)")
        #expect(certificate.fingerprint == expectedFingerprint)
    }

    @Test func garbageIsNotACertificate() {
        #expect(X509Certificate(der: Data([0x30, 0x82, 0xFF])) == nil)
        #expect(X509Certificate(der: Data()) == nil)
    }

    @Test func storeRoundTrip() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "dp-certstore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TrustedCertificateStore(fileURL: folder.appending(path: "certs.json"))
        #expect(await store.entry(host: "h", port: 21) == nil)
        let entry = TrustedCertificateStore.Entry(certificateFingerprint: "AA", publicKeyPin: "sha256//x")
        try await store.trust(entry, host: "H", port: 21)
        #expect(await TrustedCertificateStore(fileURL: folder.appending(path: "certs.json"))
            .entry(host: "h", port: 21) == entry)
        #expect(await store.entry(host: "h", port: 990) == nil)
    }
}
