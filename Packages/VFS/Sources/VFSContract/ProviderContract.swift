import Core
import Foundation
import VFS

/// The shared behavioural contract every ``FileSystemProvider`` must satisfy.
///
/// Usage in a provider's test target (Swift Testing):
/// ```swift
/// @Test(arguments: ProviderContract.Case.allCases)
/// func contract(_ testCase: ProviderContract.Case) async throws {
///     try await ProviderContract.run(testCase, provider: makeProvider(), scratch: tempRoot)
/// }
/// ```
/// Each case works in its own fresh subdirectory of `scratch`. `scratch` must be an existing,
/// empty, disposable directory, **never a real user folder**.
public enum ProviderContract {
    /// One contract check. Each case is a separate test, so failures are reported individually.
    public enum Case: String, CaseIterable, Sendable, CustomStringConvertible {
        case statScratchIsDirectory
        case statMissingThrowsNotFound
        case makeDirectoryCreatesListedDirectory
        case makeDirectoryOnExistingThrows
        case makeDirectoryWithMissingParentThrows
        case listEmptyDirectory
        case listReturnsAllChildrenAcrossBatches
        case listMissingThrowsNotFound
        case listFileThrowsNotADirectory
        case writeThenReadRoundTrip
        case readByteRange
        case uncommittedWriteIsInvisible
        case abortedWriteLeavesNothingBehind
        case writeExistingWithoutOverwriteThrows
        case writeWithOverwriteReplaces
        case moveRenamesFile
        case moveDirectoryMovesChildren
        case moveOntoExistingThrows
        case moveIntoItselfThrows
        case deleteFile
        case deleteNonEmptyDirectoryRequiresRecursive
        case trashRemovesItemAndReportsLocation
        case trashMissingThrowsNotFound
        case nativeCopyCopiesFile
        case nativeCopyExistingWithoutOverwriteThrows
        case nativeCopyWithOverwriteReplaces
        case nativeCopyDirectoryThrows
        case nativeCopyCancelledMidwayLeavesNothing

        public var description: String {
            rawValue
        }

        /// Capabilities the case needs. If the provider lacks them, the case is skipped.
        public var requiredCapabilities: ProviderCapabilities {
            switch self {
            case .statScratchIsDirectory, .statMissingThrowsNotFound, .listMissingThrowsNotFound:
                []
            case .makeDirectoryCreatesListedDirectory, .makeDirectoryOnExistingThrows,
                 .makeDirectoryWithMissingParentThrows, .listEmptyDirectory:
                [.makeDirectory]
            case .listReturnsAllChildrenAcrossBatches, .listFileThrowsNotADirectory, .writeThenReadRoundTrip,
                 .uncommittedWriteIsInvisible, .abortedWriteLeavesNothingBehind,
                 .writeExistingWithoutOverwriteThrows, .writeWithOverwriteReplaces:
                [.makeDirectory, .write]
            case .readByteRange:
                [.makeDirectory, .write, .randomAccess]
            case .moveRenamesFile, .moveDirectoryMovesChildren, .moveOntoExistingThrows, .moveIntoItselfThrows:
                [.makeDirectory, .write, .move]
            case .deleteFile, .deleteNonEmptyDirectoryRequiresRecursive:
                [.makeDirectory, .write, .delete]
            case .trashRemovesItemAndReportsLocation, .trashMissingThrowsNotFound:
                [.makeDirectory, .write, .trash]
            case .nativeCopyCopiesFile, .nativeCopyExistingWithoutOverwriteThrows, .nativeCopyWithOverwriteReplaces,
                 .nativeCopyDirectoryThrows, .nativeCopyCancelledMidwayLeavesNothing:
                [.makeDirectory, .write, .nativeCopy]
            }
        }
    }

    /// Result of running one case.
    public enum Outcome: Equatable, Sendable {
        /// All checks passed.
        case passed
        /// The provider lacks the capabilities the case needs.
        case skipped(missing: ProviderCapabilities)
    }

    /// Runs one contract case.
    /// - Throws: ``ContractFailure`` when the provider violates the contract, or the provider's own error.
    @discardableResult
    public static func run(
        _ testCase: Case,
        provider: any FileSystemProvider,
        scratch: VFSPath
    ) async throws -> Outcome {
        let missing = testCase.requiredCapabilities.subtracting(provider.capabilities)
        guard missing.isEmpty else { return .skipped(missing: missing) }

        let context = Context(provider: provider, scratch: scratch, testCase: testCase)
        try await context.execute()
        return .passed
    }
}

/// A violated contract expectation.
public struct ContractFailure: Error, CustomStringConvertible, Sendable {
    /// What was expected.
    public let message: String
    /// The contract case that failed.
    public let testCase: ProviderContract.Case

    public var description: String {
        "[\(testCase)] \(message)"
    }
}

struct Context {
    let provider: any FileSystemProvider
    let scratch: VFSPath
    let testCase: ProviderContract.Case

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func execute() async throws {
        switch testCase {
        case .statScratchIsDirectory:
            try await check(provider.stat(scratch).kind == .directory, "stat(scratch) must be a directory")

        case .statMissingThrowsNotFound:
            try await expectError("stat of a missing path", isNotFound) {
                _ = try await provider.stat(scratch.appending("missing-\(UUID().uuidString)"))
            }

        case .makeDirectoryCreatesListedDirectory:
            let dir = try await makeSandbox()
            let child = try dir.appending("child")
            try await provider.makeDirectory(child)
            try await check(provider.stat(child).kind == .directory, "new directory must stat as directory")
            let names = try await provider.listAll(dir).map(\.name)
            try check(names == ["child"], "listing must contain exactly the new directory, got \(names)")

        case .makeDirectoryOnExistingThrows:
            let dir = try await makeSandbox()
            try await expectError("makeDirectory on existing path", isAlreadyExists) {
                try await provider.makeDirectory(dir)
            }

        case .makeDirectoryWithMissingParentThrows:
            let dir = try await makeSandbox()
            try await expectError("makeDirectory with missing parent", isNotFound) {
                try await provider.makeDirectory(dir.appending("a").appending("b"))
            }

        case .listEmptyDirectory:
            let dir = try await makeSandbox()
            try await check(provider.listAll(dir).isEmpty, "a new directory must list as empty")

        case .listReturnsAllChildrenAcrossBatches:
            let dir = try await makeSandbox()
            let count = 250
            for index in 0 ..< count {
                try await provider.writeAll(dir.appending("file-\(index).txt"), data: Data("\(index)".utf8))
            }
            let items = try await provider.listAll(dir)
            try check(items.count == count, "expected \(count) items, got \(items.count)")
            try check(Set(items.map(\.path)).count == count, "listing must not contain duplicates")
            try check(items.allSatisfy { $0.path.parent == dir }, "every item must be a direct child")
            try check(items.allSatisfy { $0.kind == .file }, "written entries must be files")

        case .listMissingThrowsNotFound:
            try await expectError("list of a missing path", isNotFound) {
                _ = try await provider.listAll(scratch.appending("missing-\(UUID().uuidString)"))
            }

        case .listFileThrowsNotADirectory:
            let file = try await makeSandbox().appending("f")
            try await provider.writeAll(file, data: Data("x".utf8))
            try await expectError("list of a file", isNotADirectory) { _ = try await provider.listAll(file) }

        case .writeThenReadRoundTrip:
            let file = try await makeSandbox().appending("data.bin")
            let payload = Self.payload(300 * 1024)
            let writer = try await provider.write(file, options: .init(expectedSize: Int64(payload.count)))
            // Several chunks, to exercise appending.
            for start in stride(from: 0, to: payload.count, by: 50000) {
                try await writer.write(payload[start ..< min(start + 50000, payload.count)])
            }
            try await writer.commit()
            try await check(provider.readAll(file) == payload, "read data must equal written data")
            try await check(provider.stat(file).size == Int64(payload.count), "stat size must match")

        case .readByteRange:
            let file = try await makeSandbox().appending("data.bin")
            let payload = Self.payload(1000)
            try await provider.writeAll(file, data: payload)
            let slice = try await provider.readAll(file, range: 100 ..< 250)
            try check(slice == payload[100 ..< 250], "ranged read must return exactly the requested bytes")

        case .uncommittedWriteIsInvisible:
            let dir = try await makeSandbox()
            let file = try dir.appending("partial.bin")
            let writer = try await provider.write(file, options: .init())
            try await writer.write(Self.payload(4096))
            try await expectError("stat of an uncommitted file", isNotFound) { _ = try await provider.stat(file) }
            let names = try await provider.listAll(dir).map(\.name)
            try check(!names.contains("partial.bin"), "an uncommitted file must not be listed under its real name")
            await writer.abort()

        case .abortedWriteLeavesNothingBehind:
            let dir = try await makeSandbox()
            let writer = try await provider.write(dir.appending("aborted.bin"), options: .init())
            try await writer.write(Self.payload(4096))
            await writer.abort()
            await writer.abort() // must be idempotent
            let names = try await provider.listAll(dir).map(\.name)
            try check(names.isEmpty, "abort must remove temp data, found \(names)")
            try await expectError("write after abort", isWriterClosed) { try await writer.write(Data([1])) }

        case .writeExistingWithoutOverwriteThrows:
            let file = try await makeSandbox().appending("f")
            try await provider.writeAll(file, data: Data("original".utf8))
            try await expectError("write over existing file without overwrite", isAlreadyExists) {
                try await provider.writeAll(file, data: Data("new".utf8))
            }
            try await check(provider.readAll(file) == Data("original".utf8), "original content must be untouched")

        case .writeWithOverwriteReplaces:
            let file = try await makeSandbox().appending("f")
            try await provider.writeAll(file, data: Data("original content".utf8))
            try await provider.writeAll(file, data: Data("new".utf8), options: .init(overwrite: true))
            try await check(provider.readAll(file) == Data("new".utf8), "overwrite must replace content fully")

        case .moveRenamesFile:
            let dir = try await makeSandbox()
            let from = try dir.appending("a.txt")
            let to = try dir.appending("b.txt")
            try await provider.writeAll(from, data: Data("abc".utf8))
            try await provider.move(from, to: to)
            try await check(provider.readAll(to) == Data("abc".utf8), "moved file must keep its content")
            try await expectError("stat of a moved-away path", isNotFound) { _ = try await provider.stat(from) }

        case .moveDirectoryMovesChildren:
            let dir = try await makeSandbox()
            let from = try dir.appending("src")
            try await provider.makeDirectory(from)
            try await provider.writeAll(from.appending("inner.txt"), data: Data("x".utf8))
            let to = try dir.appending("dst")
            try await provider.move(from, to: to)
            try await check(provider.readAll(to.appending("inner.txt")) == Data("x".utf8), "children must move")
            try await expectError("stat of the old directory", isNotFound) { _ = try await provider.stat(from) }

        case .moveOntoExistingThrows:
            let dir = try await makeSandbox()
            let a = try dir.appending("a")
            let b = try dir.appending("b")
            try await provider.writeAll(a, data: Data("a".utf8))
            try await provider.writeAll(b, data: Data("b".utf8))
            try await expectError("move onto an existing file", isAlreadyExists) { try await provider.move(a, to: b) }
            try await check(provider.readAll(b) == Data("b".utf8), "destination must be untouched")

        case .moveIntoItselfThrows:
            let dir = try await makeSandbox()
            let src = try dir.appending("src")
            try await provider.makeDirectory(src)
            try await expectError("move a directory into itself", isAnyError) {
                try await provider.move(src, to: src.appending("inner"))
            }
            try await check(provider.stat(src).kind == .directory, "source must survive a rejected move")

        case .deleteFile:
            let file = try await makeSandbox().appending("f")
            try await provider.writeAll(file, data: Data("x".utf8))
            try await provider.delete(file, recursive: false)
            try await expectError("stat of a deleted file", isNotFound) { _ = try await provider.stat(file) }

        case .trashRemovesItemAndReportsLocation, .trashMissingThrowsNotFound, .nativeCopyCopiesFile,
             .nativeCopyExistingWithoutOverwriteThrows, .nativeCopyWithOverwriteReplaces, .nativeCopyDirectoryThrows,
             .nativeCopyCancelledMidwayLeavesNothing:
            try await executeOptional()

        case .deleteNonEmptyDirectoryRequiresRecursive:
            let dir = try await makeSandbox()
            let sub = try dir.appending("sub")
            try await provider.makeDirectory(sub)
            try await provider.writeAll(sub.appending("f"), data: Data("x".utf8))
            try await expectError("non-recursive delete of a non-empty directory", isDirectoryNotEmpty) {
                try await provider.delete(sub, recursive: false)
            }
            try await check(provider.readAll(sub.appending("f")) == Data("x".utf8), "content must survive")
            try await provider.delete(sub, recursive: true)
            try await expectError("stat of a recursively deleted directory", isNotFound) {
                _ = try await provider.stat(sub)
            }
        }
    }

    // MARK: Helpers

    /// A fresh, uniquely named directory for one case.
    func makeSandbox() async throws -> VFSPath {
        let dir = try scratch.appending("\(testCase.rawValue)-\(UUID().uuidString.prefix(8))")
        try await provider.makeDirectory(dir)
        return dir
    }

    func check(_ condition: Bool, _ message: @autoclosure () -> String) throws {
        if !condition {
            throw ContractFailure(message: message(), testCase: testCase)
        }
    }

    func expectError(
        _ what: String,
        _ matches: (VFSError) -> Bool,
        _ body: () async throws -> Void
    ) async throws {
        do {
            try await body()
        } catch let error as VFSError {
            try check(matches(error), "\(what): unexpected VFSError \(error)")
            return
        } catch {
            throw ContractFailure(message: "\(what): expected VFSError, got \(error)", testCase: testCase)
        }
        throw ContractFailure(message: "\(what): expected an error, but it succeeded", testCase: testCase)
    }

    /// Deterministic, non-repeating-looking bytes.
    static func payload(_ count: Int) -> Data {
        Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
    }
}

func isNotFound(_ error: VFSError) -> Bool {
    if case .notFound = error {
        return true
    }
    return false
}

func isAlreadyExists(_ error: VFSError) -> Bool {
    if case .alreadyExists = error {
        return true
    }
    return false
}

func isNotADirectory(_ error: VFSError) -> Bool {
    if case .notADirectory = error {
        return true
    }
    return false
}

func isDirectoryNotEmpty(_ error: VFSError) -> Bool {
    if case .directoryNotEmpty = error {
        return true
    }
    return false
}

func isWriterClosed(_ error: VFSError) -> Bool {
    if case .writerClosed = error {
        return true
    }
    return false
}

/// Providers report "move into itself" differently (the in-memory provider has a dedicated case,
/// POSIX returns EINVAL), so any VFSError is accepted as long as the source survives.
private func isAnyError(_: VFSError) -> Bool {
    true
}
