import Darwin
import Foundation

/// Whether the app has Full Disk Access (System Settings ▸ Privacy & Security).
public enum FullDiskAccessState: Equatable, Sendable {
    /// Not checked yet, or a check is running.
    case checking
    /// The app can read folders that macOS protects (Mail, Safari, …).
    case granted
    /// macOS refused access to a protected folder.
    case denied
    /// None of the probe folders exist, so the state can't be told.
    case unknown
}

/// Tells whether the app has Full Disk Access. A protocol so tests can use a stub.
public protocol FullDiskAccessChecking: Sendable {
    /// Checks the current state. Called again whenever the app becomes active, since the user
    /// grants access in System Settings while DualPane keeps running.
    func check() async -> FullDiskAccessState
}

/// Checks Full Disk Access by opening folders that macOS protects with TCC.
///
/// macOS has no public API that answers "do I have Full Disk Access?". The usual way is to try a
/// protected folder: without access `opendir` fails with `EPERM`. Only the folder is opened; no
/// entry and no file contents are read.
public struct ProbingFullDiskAccessChecker: FullDiskAccessChecking {
    /// The folders tried, in order. The first one that exists decides.
    public let probes: [URL]

    /// Creates a checker. `probes` defaults to TCC-protected folders in the user's Library.
    public init(probes: [URL]? = nil) {
        self.probes = probes ?? Self.defaultProbes
    }

    /// `~/Library/Safari`, `~/Library/Mail` and the user's TCC database folder: present on almost
    /// every Mac and readable only with Full Disk Access.
    public static var defaultProbes: [URL] {
        let library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
        return ["Safari", "Mail", "Application Support/com.apple.TCC"].map {
            library.appending(path: $0, directoryHint: .isDirectory)
        }
    }

    /// A `Sendable` struct's `async` method runs off the main actor, so the probe never blocks the UI.
    public func check() async -> FullDiskAccessState {
        for probe in probes {
            if let state = Self.probe(probe.path) {
                return state
            }
        }
        return .unknown
    }

    /// `granted` / `denied` for an existing folder, `nil` when it doesn't exist (try the next one).
    private static func probe(_ path: String) -> FullDiskAccessState? {
        guard let directory = opendir(path) else {
            return errno == EPERM || errno == EACCES ? .denied : nil
        }
        closedir(directory)
        return .granted
    }
}
