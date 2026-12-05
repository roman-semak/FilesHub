import Logging
import os

/// Routes swift-log (used by Citadel and SwiftNIO) into `os.Logger`.
///
/// Without this, swift-log's default handler prints every `info` message to stdout, and Citadel
/// logs remote paths at that level. We forward only warnings and errors, with the message marked
/// private so it is redacted in logs collected from users' Macs.
public enum RemoteLogging {
    /// Installs the bridge. Call once at app start: swift-log allows a single bootstrap per process.
    public static func bootstrap() {
        LoggingSystem.bootstrap { label in OSLogHandler(label: label) }
    }
}

struct OSLogHandler: LogHandler {
    private let logger: os.Logger
    var logLevel: Logging.Logger.Level = .warning
    var metadata: Logging.Logger.Metadata = [:]

    init(label: String) {
        logger = os.Logger(subsystem: "app.dualpane", category: "remote.\(label)")
    }

    subscript(metadataKey key: String) -> Logging.Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        // Metadata is dropped on purpose: libraries may put paths or hosts there.
        switch event.level {
        case .critical, .error:
            logger.error("\(event.message.description, privacy: .private)")
        default:
            logger.warning("\(event.message.description, privacy: .private)")
        }
    }
}
