import Foundation
import Testing
@testable import Features

struct EncodingDetectionTests {
    @Test func bomDecides() {
        #expect(EncodingDetector.detect(Data([0xEF, 0xBB, 0xBF, 0x41])) == DetectedEncoding(.utf8, hasBOM: true))
        #expect(EncodingDetector.detect(Data([0xFF, 0xFE, 0x41, 0x00])) == DetectedEncoding(
            .utf16LittleEndian,
            hasBOM: true
        ))
        #expect(EncodingDetector.detect(Data([0xFE, 0xFF, 0x00, 0x41])) == DetectedEncoding(
            .utf16BigEndian,
            hasBOM: true
        ))
    }

    @Test func asciiAndValidUTF8AreUTF8() {
        #expect(EncodingDetector.detect(Data("plain text\n".utf8)) == DetectedEncoding(.utf8))
        #expect(EncodingDetector.detect(Data("Привіт, світе! café 🎉".utf8)) == DetectedEncoding(.utf8))
        #expect(EncodingDetector.detect(Data()) == DetectedEncoding(.utf8))
    }

    @Test func utf8CutInTheMiddleOfACharacterIsStillUTF8() {
        let bytes = Array("абв".utf8)
        #expect(EncodingDetector.detect(Data(bytes.dropLast())) == DetectedEncoding(.utf8))
    }

    @Test func invalidUTF8IsRejected() {
        #expect(!EncodingDetector.isValidUTF8([0xC0, 0x80], allowTruncatedEnd: false)) // overlong
        #expect(!EncodingDetector.isValidUTF8([0xED, 0xA0, 0x80], allowTruncatedEnd: false)) // surrogate
        #expect(!EncodingDetector.isValidUTF8([0x41, 0xFF], allowTruncatedEnd: true))
        #expect(!EncodingDetector.isValidUTF8([0xE0, 0x41], allowTruncatedEnd: true))
    }

    @Test func utf16WithoutBOMByZeroBytes() throws {
        let little = try #require("Hello, world".data(using: .utf16LittleEndian))
        let big = try #require("Hello, world".data(using: .utf16BigEndian))
        #expect(EncodingDetector.detect(little) == DetectedEncoding(.utf16LittleEndian))
        #expect(EncodingDetector.detect(big) == DetectedEncoding(.utf16BigEndian))
    }

    @Test func cyrillicCodePageFallsBackToWindows1251() throws {
        let data = try #require("Привіт, як справи? Їжак і ґанок.".data(using: .windowsCP1251))
        #expect(EncodingDetector.detect(data) == DetectedEncoding(.windows1251))
        #expect(TextEncoding.windows1251.decode(data) == "Привіт, як справи? Їжак і ґанок.")
    }

    @Test func westernCodePageFallsBackToWindows1252() throws {
        let data = try #require("Grüße aus Köln, café crème".data(using: .windowsCP1252))
        #expect(EncodingDetector.detect(data) == DetectedEncoding(.windows1252))
    }

    @Test func singleByteDecodingNeverFails() {
        // 0x98 is undefined in Windows-1251: Latin-1 takes over instead of showing nothing.
        #expect(TextEncoding.windows1251.decode(Data([0x41, 0x98])) != nil)
    }

    @Test func lineEndings() {
        #expect(LineEnding.detect(in: "a\nb\n") == .lf)
        #expect(LineEnding.detect(in: "a\r\nb\r\nc\n") == .crlf)
        #expect(LineEnding.detect(in: "a\rb\r") == .cr)
        #expect(LineEnding.detect(in: "no breaks") == .lf)
        #expect(LineEnding.normalize("a\r\nb\rc\n") == "a\nb\nc\n")
        #expect(LineEnding.crlf.apply(to: "a\nb") == "a\r\nb")
    }

    @Test func binaryDetection() {
        #expect(ContentSniffer.classify(Data([0x7F, 0x45, 0x4C, 0x46, 0x02, 0x01, 0x00, 0x00])) == .binary)
        #expect(ContentSniffer.classify(Data("{\"a\": 1}\n".utf8)) == .text(DetectedEncoding(.utf8)))
        #expect(ContentSniffer.classify(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0])) == .image)
        #expect(ContentSniffer.classify(Data("GIF89a....".utf8)) == .image)
        let controls = Data((0 ..< 100).map { UInt8($0 % 8 + 1) })
        #expect(ContentSniffer.classify(controls) == .binary)
    }

    @Test func utf16TextIsNotBinary() throws {
        let data = try #require("Text in UTF-16".data(using: .utf16LittleEndian))
        #expect(ContentSniffer.classify(Data([0xFF, 0xFE]) + data) == .text(DetectedEncoding(
            .utf16LittleEndian,
            hasBOM: true
        )))
    }
}
