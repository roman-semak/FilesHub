import Core
import Foundation
import Operations
import VFS

/// The two panes a command ran against: their file systems and folders.
public struct PluginTargets: Sendable {
    /// One pane.
    public struct Pane: Sendable {
        /// The pane's file system.
        public var provider: any FileSystemProvider
        /// The pane's folder.
        public var folder: VFSPath

        /// Creates a pane target.
        public init(provider: any FileSystemProvider, folder: VFSPath) {
            self.provider = provider
            self.folder = folder
        }
    }

    /// The active pane: items, new folders and renames live here.
    public var active: Pane
    /// The other pane: copy and move destinations live here.
    public var other: Pane

    /// Creates targets.
    public init(active: Pane, other: Pane) {
        self.active = active
        self.other = other
    }
}

/// Turns what a plugin asked for into operation requests for the engine. Everything is checked
/// before anything is submitted, so one bad action means none run.
public enum PluginOperationPlanner {
    /// The requests for `actions`, in order.
    /// - Throws: ``PluginError/invalidRequest(_:)`` for a bad path or name, or a Trash request on a
    ///   file system without a Trash (never turned into a permanent delete).
    public static func requests(
        for actions: [PluginAction], targets: PluginTargets
    ) throws(PluginError) -> [OperationRequest] {
        var result: [OperationRequest] = []
        for action in actions {
            try result.append(request(for: action, targets: targets))
        }
        return result
    }

    private static func request(
        for action: PluginAction,
        targets: PluginTargets
    ) throws(PluginError) -> OperationRequest {
        let active = targets.active
        switch action {
        case let .copy(items, folder):
            return try .copy(transfer(items, folder, targets))
        case let .move(items, folder):
            return try .move(transfer(items, folder, targets))
        case let .trash(items):
            guard active.provider.capabilities.contains(.trash) else {
                throw .invalidRequest(String(localized: "This location has no Trash.", bundle: .module))
            }
            return try .trash(
                active.provider,
                items.map { path throws(PluginError) in try resolve(path, in: active.folder) }
            )
        case let .makeDirectory(path):
            return try .makeDirectory(Location(active.provider, resolve(path, in: active.folder)))
        case let .rename(path, newName):
            guard isValidName(newName) else {
                throw .invalidRequest(String(localized: "“\(newName)” isn’t a valid name.", bundle: .module))
            }
            return try .rename(Location(active.provider, resolve(path, in: active.folder)), newName: newName)
        }
    }

    private static func transfer(
        _ items: [String],
        _ folder: String?,
        _ targets: PluginTargets
    ) throws(PluginError) -> Transfer {
        let sources = try items.map { path throws(PluginError) in try resolve(path, in: targets.active.folder) }
        let destination = try folder.map { path throws(PluginError) in
            try resolve(path, in: targets.other.folder, allowsRoot: true)
        }
        return Transfer(
            from: targets.active.provider, items: sources, to: targets.other.provider,
            folder: destination ?? targets.other.folder
        )
    }

    /// An absolute path as is, a relative one below `base`. The root is only allowed as a
    /// destination folder, never as an item to move, trash or rename.
    static func resolve(_ text: String, in base: VFSPath, allowsRoot: Bool = false) throws(PluginError) -> VFSPath {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let absolute = trimmed.hasPrefix("/") ? trimmed : base.string + "/" + trimmed
        guard !trimmed.isEmpty, let path = try? VFSPath(absolute), allowsRoot || !path.isRoot else {
            throw .invalidRequest(String(localized: "“\(text)” isn’t a usable path.", bundle: .module))
        }
        return path
    }

    private static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }
}
