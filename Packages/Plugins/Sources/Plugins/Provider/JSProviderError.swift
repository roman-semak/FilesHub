import Core
import Foundation
import VFS

/// What went wrong with a plugin's file system that isn't a ``VFSError`` of its own.
public enum JSProviderError: Error, Sendable, Equatable, LocalizedError {
    /// The script returned something that isn't what the API asks for; the problem is attached.
    case invalidResponse(String)
    /// A failure without a better description (the error's type is attached).
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidResponse(problem):
            String(localized: "The plugin’s file system returned invalid data: \(problem)", bundle: .module)
        case let .failed(reason):
            String(localized: "The plugin’s file system failed: \(reason)", bundle: .module)
        }
    }

    /// The ``VFSError`` (or other error) for `error` from a call about `path`. A script's error
    /// `code` maps to the matching ``VFSError``; everything else keeps its error as the underlying
    /// one, so a failed call is always reported as a failure.
    static func map(_ error: any Error, path: VFSPath) -> any Error {
        switch error {
        case let error as VFSError:
            error
        case is CancellationError:
            VFSError.cancelled
        case let failure as PluginCallFailure:
            map(failure, path: path)
        case let error as PluginError:
            VFSError.underlying(path: path, error: error)
        case let error as PluginValueError:
            VFSError.underlying(path: path, error: error)
        case let error as JSProviderError:
            VFSError.underlying(path: path, error: error)
        default:
            VFSError.underlying(path: path, error: JSProviderError.failed(String(describing: type(of: error))))
        }
    }

    private static func map(_ failure: PluginCallFailure, path: VFSPath) -> any Error {
        switch failure.code {
        case "notFound": VFSError.notFound(path)
        case "alreadyExists": VFSError.alreadyExists(path)
        case "notADirectory": VFSError.notADirectory(path)
        case "isADirectory": VFSError.isADirectory(path)
        case "directoryNotEmpty": VFSError.directoryNotEmpty(path)
        case "permissionDenied": VFSError.permissionDenied(path)
        case "unsupported": VFSError.unsupported(failure.message)
        default: VFSError.underlying(path: path, error: failure)
        }
    }
}
