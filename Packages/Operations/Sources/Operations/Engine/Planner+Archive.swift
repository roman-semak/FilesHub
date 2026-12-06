import Core
import VFS

extension Planner {
    /// Walks the items to pack: folders before their contents, entries named relative to the
    /// items' own folder. Symlinks are packed as links, never followed; sockets and devices are left out.
    func planArchive(_ job: ArchiveCreation) async throws -> Plan {
        guard !job.items.isEmpty else { throw OperationError.invalidName("") }
        try Self.validate(job.target.name)
        var members: [ArchiveMember] = []
        for path in job.items {
            let item = try await stat(path, in: job.source)
            try await collect(item, entryPath: item.name, job: job, into: &members)
        }
        var plan = Plan()
        plan.append(.createArchive(job, members: members))
        return plan
    }

    private func collect(
        _ item: FileItem,
        entryPath: String,
        job: ArchiveCreation,
        into members: inout [ArchiveMember]
    ) async throws {
        try Task.checkCancellation()
        // An archive being replaced in a folder that is being packed must not end up inside itself.
        if job.source.id == job.destination.id, item.path == job.target {
            return
        }
        switch item.kind {
        case .file, .symlink:
            members.append(ArchiveMember(item: item, entryPath: entryPath))
        case .directory:
            members.append(ArchiveMember(item: item, entryPath: entryPath))
            do {
                let children = try await job.source.listAll(item.path)
                try Task.checkCancellation()
                for child in children.sorted(by: { $0.name < $1.name }) {
                    try await collect(child, entryPath: entryPath + "/" + child.name, job: job, into: &members)
                }
            } catch let error as VFSError {
                throw OperationError.provider(error)
            }
        case .other:
            return
        }
        onProgress(members.count, 0)
    }
}
