import Core
import Foundation
import Testing
import VFS
import VFSTestSupport
@testable import Features

/// A provider that only streams from the start, to test the fallback without ranged reads.
private struct SequentialOnly: FileSystemProvider {
    let base: InMemoryProvider
    var id: ProviderID {
        base.id
    }

    var capabilities: ProviderCapabilities {
        []
    }

    func list(_ path: VFSPath) -> AsyncThrowingStream<[FileItem], Error> {
        base.list(path)
    }

    func stat(_ path: VFSPath) async throws -> FileItem {
        try await base.stat(path)
    }

    func read(
        _ path: VFSPath,
        range _: Range<Int64>?
    ) -> AsyncThrowingStream<Data, Error> {
        base.read(path, range: nil)
    }

    func write(_ path: VFSPath, options: WriteOptions) async throws -> any FileWriter {
        try await base.write(path, options: options)
    }

    func move(_ from: VFSPath, to: VFSPath) async throws {
        try await base.move(from, to: to)
    }

    func delete(_ path: VFSPath, recursive: Bool) async throws {
        try await base.delete(path, recursive: recursive)
    }

    func makeDirectory(_ path: VFSPath) async throws {
        try await base.makeDirectory(path)
    }

    func watch(_: VFSPath) -> AsyncStream<ChangeEvent>? {
        nil
    }
}

struct PagingTests {
    let provider = InMemoryProvider(chunkSize: 1000)
    let path: VFSPath
    let content: Data

    init() async throws {
        path = try VFSPath("/big.bin")
        content = Data((0 ..< 10000).map { UInt8($0 % 251) })
        try await provider.writeAll(path, data: content)
    }

    @Test func rangesAcrossPagesReturnTheRightBytes() async throws {
        let reader = PagedFileReader(provider: provider, path: path, size: 10000, pageSize: 4096)
        #expect(try await reader.bytes(in: 0 ..< 10) == content.prefix(10))
        #expect(try await reader.bytes(in: 4000 ..< 4200) == content[4000 ..< 4200])
        #expect(try await reader.bytes(in: 8000 ..< 20000) == content[8000 ..< 10000])
        #expect(try await reader.bytes(in: 12000 ..< 13000).isEmpty)
    }

    @Test func providersWithoutRangesStreamAndSkip() async throws {
        let reader = PagedFileReader(provider: SequentialOnly(base: provider), path: path, size: 10000, pageSize: 3000)
        #expect(try await reader.bytes(in: 2500 ..< 7100) == content[2500 ..< 7100])
    }

    @Test func windowsJoinWithoutGapsOrBrokenCharacters() {
        let line = "рядок ✓ line 🎉\n"
        let text = String(repeating: line, count: 200)
        let data = Data(text.utf8)
        let encoding = DetectedEncoding(.utf8)
        var start: Int64 = 0
        var joined = ""
        while start < Int64(data.count) {
            let slice = data[Int(start) ..< min(data.count, Int(start) + 333)]
            let window = TextWindowDecoder.decode(
                Data(slice), at: start, fileSize: Int64(data.count), encoding: encoding, trim: .init(
                    start: false,
                    end: true
                )
            )
            #expect(window.byteRange.lowerBound == start)
            #expect(window.text.hasSuffix("\n") || window.byteRange.upperBound == Int64(data.count))
            joined += window.text
            start = window.byteRange.upperBound
        }
        #expect(joined == text)
    }

    @Test func windowInTheMiddleSkipsPartialCharactersAndLines() {
        let data = Data("абв\nгде\nжзи\n".utf8)
        // Offset 1 is inside "а" (2 bytes); the window ends inside "з".
        let window = TextWindowDecoder.decode(
            Data(data[1 ..< 17]), at: 1, fileSize: Int64(data.count), encoding: DetectedEncoding(.utf8),
            trim: .init(start: true, end: false)
        )
        #expect(window.text == "где\nж")
        #expect(window.byteRange == 7 ..< 16)
    }

    @Test func utf16WindowsAlignToCodeUnitsAfterTheBOM() throws {
        let body = try #require("ab\ncd\n".data(using: .utf16LittleEndian))
        let data = Data([0xFF, 0xFE]) + body
        let encoding = DetectedEncoding(.utf16LittleEndian, hasBOM: true)
        let whole = TextWindowDecoder.decode(
            data,
            at: 0,
            fileSize: Int64(data.count),
            encoding: encoding,
            trim: .init(start: true, end: true)
        )
        #expect(whole.text == "ab\ncd\n")
        // Starting at an odd offset (inside "a") moves to the next unit.
        let odd = TextWindowDecoder.decode(
            Data(data[3...]), at: 3, fileSize: Int64(data.count), encoding: encoding, trim: .init(
                start: false,
                end: false
            )
        )
        #expect(odd.text == "b\ncd\n")
    }

    @Test func hexDump() {
        let dump = HexFormatter.format(Data("Hello\n".utf8) + Data([0, 0xFF]), offset: 16)
        #expect(dump == "00000010  48 65 6C 6C 6F 0A 00 FF" + String(repeating: " ", count: 25) + " |Hello...|\n")
        let full = HexFormatter.format(Data(0 ..< 16))
        #expect(full.hasPrefix("00000000  00 01 02 03 04 05 06 07  08 09 0A 0B 0C 0D 0E 0F |"))
    }
}
