import Foundation
import os

/// Saved connection profiles in one JSON file (see ADR 0009). Never holds secrets.
///
/// Version 2 (M4) adds S3, WebDAV, SMB and cloud kinds and their fields. A version 1 file reads
/// as is; the first save writes version 2 and keeps the old file as `connections.v1.json`,
/// because an older DualPane refuses a newer file and would otherwise show no servers at all.
///
/// An actor, so concurrent edits from different windows are applied one at a time
/// and the file is never written by two callers at once.
public actor ConnectionStore {
    private struct File: Codable {
        var version: Int
        var profiles: [ConnectionProfile]
    }

    private static let currentVersion = 2
    private static let logger = Logger(subsystem: "app.dualpane", category: "connections")

    private let fileURL: URL
    private var cache: [ConnectionProfile]?
    /// Version of the file on disk when it was loaded; older ones are backed up before the first save.
    private var loadedVersion: Int?

    /// Creates a store backed by `fileURL`. The file is created on the first save.
    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// The default location: `~/Library/Application Support/DualPane/connections.json`.
    public static func defaultFileURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return support.appending(path: "DualPane", directoryHint: .isDirectory)
            .appending(path: "connections.json", directoryHint: .notDirectory)
    }

    /// All profiles, sorted by name. An absent file means no profiles.
    public func profiles() throws -> [ConnectionProfile] {
        if let cache {
            return cache
        }
        let loaded = try load()
        cache = loaded
        return loaded
    }

    /// The profile with this id, if saved.
    public func profile(id: UUID) throws -> ConnectionProfile? {
        try profiles().first { $0.id == id }
    }

    /// Adds the profile or replaces the saved one with the same id.
    public func save(_ profile: ConnectionProfile) throws {
        var all = try profiles()
        if let index = all.firstIndex(where: { $0.id == profile.id }) {
            all[index] = profile
        } else {
            all.append(profile)
        }
        try write(all)
    }

    /// Removes the profile with this id. Removing an unknown id does nothing.
    public func remove(id: UUID) throws {
        let all = try profiles()
        let remaining = all.filter { $0.id != id }
        guard remaining.count != all.count else { return }
        try write(remaining)
    }

    private func load() throws -> [ConnectionProfile] {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            throw ConnectionsError.unreadableStore(underlying: error)
        }
        let file: File
        do {
            file = try JSONDecoder().decode(File.self, from: data)
        } catch {
            throw ConnectionsError.unreadableStore(underlying: error)
        }
        guard file.version <= Self.currentVersion else {
            throw ConnectionsError.unsupportedStoreVersion(file.version)
        }
        loadedVersion = file.version
        return sorted(file.profiles)
    }

    private func write(_ profiles: [ConnectionProfile]) throws {
        let sortedProfiles = sorted(profiles)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(File(version: Self.currentVersion, profiles: sortedProfiles))
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try backUpOlderVersion()
            // .atomic writes a temp file and renames it over the old one: a crash never leaves half a file.
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            Self.logger.error("Saving connections failed: \(error.localizedDescription, privacy: .public)")
            throw ConnectionsError.unwritableStore(underlying: error)
        }
        cache = sortedProfiles
        loadedVersion = Self.currentVersion
    }

    /// Path of the copy kept when an older file is upgraded, e.g. `connections.v1.json`.
    public nonisolated func backupURL(ofVersion version: Int) -> URL {
        let base = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent().appending(path: "\(base).v\(version).json")
    }

    private func backUpOlderVersion() throws {
        guard let loadedVersion, loadedVersion < Self.currentVersion else { return }
        let backup = backupURL(ofVersion: loadedVersion)
        // An earlier upgrade's backup is the true original; never replace it.
        guard !FileManager.default.fileExists(atPath: backup.path) else { return }
        try FileManager.default.copyItem(at: fileURL, to: backup)
        Self.logger.info("Upgraded saved servers from version \(loadedVersion); kept a backup.")
    }

    private func sorted(_ profiles: [ConnectionProfile]) -> [ConnectionProfile] {
        profiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
