import Core
import Foundation
import os
import VFS

/// Cases for the optional protocols of ADR 0006: ``TrashingProvider`` and ``NativeCopyingProvider``.
extension Context {
    func executeOptional() async throws {
        switch testCase {
        case .trashRemovesItemAndReportsLocation:
            try await trashRemovesItem()
        case .trashMissingThrowsNotFound:
            let trasher = try requireTrashing()
            try await expectError("trash of a missing path", isNotFound) {
                _ = try await trasher.trash(scratch.appending("missing-\(UUID().uuidString)"))
            }
        case .nativeCopyCopiesFile:
            try await nativeCopyCopiesFile()
        case .nativeCopyExistingWithoutOverwriteThrows:
            let copier = try requireNativeCopying()
            let dir = try await makeSandbox()
            let (from, to) = try (dir.appending("a"), dir.appending("b"))
            try await provider.writeAll(from, data: Data("new".utf8))
            try await provider.writeAll(to, data: Data("original".utf8))
            try await expectError("copy over an existing file without overwrite", isAlreadyExists) {
                try await copier.copy(from, to: to, options: .init(), progress: { _ in })
            }
            try await check(provider.readAll(to) == Data("original".utf8), "destination must be untouched")
        case .nativeCopyWithOverwriteReplaces:
            let copier = try requireNativeCopying()
            let dir = try await makeSandbox()
            let (from, to) = try (dir.appending("a"), dir.appending("b"))
            try await provider.writeAll(from, data: Data("new".utf8))
            try await provider.writeAll(to, data: Data("original content".utf8))
            try await copier.copy(from, to: to, options: .init(overwrite: true), progress: { _ in })
            try await check(provider.readAll(to) == Data("new".utf8), "overwrite must replace content fully")
        case .nativeCopyDirectoryThrows:
            let copier = try requireNativeCopying()
            let dir = try await makeSandbox()
            let sub = try dir.appending("sub")
            try await provider.makeDirectory(sub)
            try await expectError("native copy of a folder", isADirectory) {
                try await copier.copy(sub, to: dir.appending("copy"), options: .init(), progress: { _ in })
            }
        case .nativeCopyCancelledMidwayLeavesNothing:
            try await nativeCopyCancelled()
        default:
            preconditionFailure("\(testCase) is not an optional-protocol case")
        }
    }

    private func trashRemovesItem() async throws {
        let trasher = try requireTrashing()
        let dir = try await makeSandbox()
        let folder = try dir.appending("folder-\(UUID().uuidString.prefix(8))")
        try await provider.makeDirectory(folder)
        try await provider.writeAll(folder.appending("inner.txt"), data: Data("x".utf8))
        let location = try await trasher.trash(folder)
        try await expectError("stat of a trashed folder", isNotFound) { _ = try await provider.stat(folder) }
        try await check(provider.listAll(dir).isEmpty, "the trashed folder must disappear from its parent")
        if let location {
            try await check(
                provider.readAll(location.appending("inner.txt")) == Data("x".utf8),
                "the reported Trash location must hold the item with its contents"
            )
            // Remove only what this case put in the Trash, so tests leave no trace.
            try await provider.delete(location, recursive: true)
        }
    }

    private func nativeCopyCopiesFile() async throws {
        let copier = try requireNativeCopying()
        let dir = try await makeSandbox()
        let (from, to) = try (dir.appending("source.bin"), dir.appending("copy.bin"))
        let payload = Self.payload(300 * 1024)
        try await provider.writeAll(from, data: payload)
        let reports = ProgressLog()
        try await copier.copy(from, to: to, options: .init(), progress: { reports.append($0) })
        try await check(provider.readAll(to) == payload, "copied data must equal the source")
        try await check(provider.readAll(from) == payload, "the source must be untouched")
        let values = reports.values
        try check(values.last == Int64(payload.count), "the last progress report must be the full size, got \(values)")
        try check(values == values.sorted(), "progress must never go backwards, got \(values)")
        let names = try await provider.listAll(dir).map(\.name).sorted()
        try check(names == ["copy.bin", "source.bin"], "no temp files may remain, found \(names)")
    }

    private func nativeCopyCancelled() async throws {
        let copier = try requireNativeCopying()
        let dir = try await makeSandbox()
        let (from, to) = try (dir.appending("source.bin"), dir.appending("copy.bin"))
        try await provider.writeAll(from, data: Self.payload(4 * 1024 * 1024))
        let task = Task {
            try await copier.copy(from, to: to, options: .init()) { _ in
                // Cancels the task that runs the copy, from inside its own progress report.
                // `withUnsafeCurrentTask` gives the task this synchronous code is running in.
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await task.value
            throw ContractFailure(message: "a copy cancelled mid-way must throw", testCase: testCase)
        } catch is CancellationError {
            // expected
        }
        let names = try await provider.listAll(dir).map(\.name)
        try check(names == ["source.bin"], "a cancelled copy must leave nothing behind, found \(names)")
    }

    private func requireTrashing() throws -> any TrashingProvider {
        guard let trasher = provider as? any TrashingProvider else {
            throw ContractFailure(message: "advertises .trash but is not a TrashingProvider", testCase: testCase)
        }
        return trasher
    }

    private func requireNativeCopying() throws -> any NativeCopyingProvider {
        guard let copier = provider as? any NativeCopyingProvider else {
            throw ContractFailure(
                message: "advertises .nativeCopy but is not a NativeCopyingProvider",
                testCase: testCase
            )
        }
        return copier
    }
}

func isADirectory(_ error: VFSError) -> Bool {
    if case .isADirectory = error {
        return true
    }
    return false
}

/// Collects progress values from a `@Sendable` callback. The lock makes it safe to append from
/// whatever thread the provider reports on (`Mutex` would need macOS 15).
final class ProgressLog: Sendable {
    private let storage = OSAllocatedUnfairLock<[Int64]>(initialState: [])

    var values: [Int64] {
        storage.withLock { $0 }
    }

    func append(_ value: Int64) {
        storage.withLock { $0.append(value) }
    }
}
