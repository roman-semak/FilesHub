import Core
import Foundation
import VFS

extension OperationRunner {
    /// Packs `members` into a new archive, streamed through the destination's ``FileWriter``:
    /// a local disk writes `.<name>.dpart` and renames it at the end, a server uploads atomically.
    /// Any error, or a cancel, aborts the writer, so no partial archive is ever left behind.
    func createArchive(_ job: ArchiveCreation, members: [ArchiveMember]) async throws -> StepOutcome {
        var target = job.target
        var overwrite = false
        if let existing = try await existingItem(at: target, in: destination) {
            let planned = FileItem(path: target, kind: .file, modified: Date())
            switch await decide(Conflict(source: planned, existing: existing), target: target) {
            case .replace: overwrite = true
            case .keepBoth: target = try await freeTarget(for: target, isDirectory: false, in: destination)
            case .skip: return .skipped
            case .stop: throw StopRequested()
            }
        }
        let encoder = try job.service.makeEncoder(format: job.format)
        let writer = try await destination.write(target, options: WriteOptions(overwrite: overwrite))
        do {
            var packed: Int64 = 0
            for member in members {
                try await gate.waitIfPaused()
                try Task.checkCancellation()
                meter.setCurrent(member.item.path)
                try await write(encoder.begin(header(for: member)), to: writer)
                if member.item.kind == .file {
                    packed = try await pack(member.item, encoder: encoder, writer: writer, packedBefore: packed)
                }
            }
            // A cancelled read stream just ends; never publish an archive that may be missing data.
            try Task.checkCancellation()
            try await write(encoder.finish(), to: writer)
            try await writer.commit()
        } catch {
            await writer.abort()
            throw error
        }
        journal.append(.created(target))
        return .done
    }

    /// Streams one file into the archive. Returns the bytes packed so far, this file included.
    private func pack(
        _ item: FileItem,
        encoder: any ArchiveEncoder,
        writer: any FileWriter,
        packedBefore: Int64
    ) async throws -> Int64 {
        let expected = item.size ?? 0
        var read: Int64 = 0
        for try await chunk in source.read(item.path, range: nil) {
            try await gate.waitIfPaused()
            try Task.checkCancellation()
            read += Int64(chunk.count)
            // The header already promised `expected` bytes: a file that grew can't be packed.
            guard read <= expected else { throw ArchiveCreationError.sizeChanged(item.path) }
            try await write(encoder.append(chunk), to: writer)
            meter.setFileBytes(packedBefore + read)
        }
        try Task.checkCancellation()
        guard read == expected else { throw ArchiveCreationError.sizeChanged(item.path) }
        return packedBefore + read
    }

    private func write(_ data: Data, to writer: any FileWriter) async throws {
        if !data.isEmpty {
            try await writer.write(data)
        }
    }

    private func header(for member: ArchiveMember) -> ArchiveEntryHeader {
        let item = member.item
        return ArchiveEntryHeader(
            path: member.entryPath,
            kind: item.kind,
            size: item.kind == .file ? item.size ?? 0 : 0,
            modified: item.modified,
            permissions: item.permissions,
            symlinkTarget: item.symlinkTarget
        )
    }
}
