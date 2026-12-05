import CryptoKit
import Foundation

/// The bits of an X.509 certificate needed to show and pin it, read straight from its DER bytes.
public struct X509Certificate: Sendable, Hashable {
    /// The certificate, DER-encoded.
    public let der: Data
    /// Its `SubjectPublicKeyInfo`, DER-encoded (what curl's public key pin hashes).
    public let subjectPublicKeyInfo: Data

    /// Parses a DER certificate. `nil` if it isn't one.
    public init?(der: Data) {
        guard let spki = Self.subjectPublicKeyInfo(of: [UInt8](der)) else { return nil }
        self.der = der
        subjectPublicKeyInfo = Data(spki)
    }

    /// SHA-256 of the certificate as uppercase hex pairs, like Keychain Access shows it.
    public var fingerprint: String {
        SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    /// curl's `CURLOPT_PINNEDPUBLICKEY` value for this certificate's key.
    public var publicKeyPin: String {
        "sha256//" + Data(SHA256.hash(data: subjectPublicKeyInfo)).base64EncodedString()
    }

    /// Certificate ::= SEQUENCE { tbsCertificate SEQUENCE { [0] version OPTIONAL, serialNumber,
    /// signature, issuer, validity, subject, subjectPublicKeyInfo, … }, … }
    private static func subjectPublicKeyInfo(of bytes: [UInt8]) -> ArraySlice<UInt8>? {
        var certificate = DERReader(bytes[...])
        guard let certificateBody = certificate.next(expecting: 0x30)?.content else { return nil }
        var outer = DERReader(certificateBody)
        guard let tbs = outer.next(expecting: 0x30)?.content else { return nil }
        var fields = DERReader(tbs)
        if fields.peekTag == 0xA0 {
            _ = fields.next()
        }
        for _ in 0 ..< 5 { // serialNumber, signature, issuer, validity, subject
            guard fields.next() != nil else { return nil }
        }
        guard let spki = fields.next(expecting: 0x30) else { return nil }
        return spki.whole
    }
}

/// Walks DER tag-length-value elements.
private struct DERReader {
    struct Element {
        let whole: ArraySlice<UInt8>
        let content: ArraySlice<UInt8>
    }

    private var bytes: ArraySlice<UInt8>

    init(_ bytes: ArraySlice<UInt8>) {
        self.bytes = bytes
    }

    var peekTag: UInt8? {
        bytes.first
    }

    mutating func next(expecting tag: UInt8? = nil) -> Element? {
        let start = bytes.startIndex
        guard bytes.count >= 2, tag.map({ bytes[start] == $0 }) ?? true else { return nil }
        var index = start + 1
        let first = Int(bytes[index])
        index += 1
        var length = first
        if first & 0x80 != 0 {
            let count = first & 0x7F
            guard count > 0, count <= 4, bytes.endIndex - index >= count else { return nil }
            length = bytes[index ..< index + count].reduce(0) { $0 << 8 | Int($1) }
            index += count
        }
        guard length >= 0, bytes.endIndex - index >= length else { return nil }
        let element = Element(whole: bytes[start ..< index + length], content: bytes[index ..< index + length])
        bytes = bytes[(index + length)...]
        return element
    }
}
