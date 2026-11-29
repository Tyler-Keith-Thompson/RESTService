import Logging
import Synchronization

/// A record a logger in the test process logged.
public struct LogRecord: Sendable {
    /// The label of the logger that logged it.
    public var label: String
    /// Its level.
    public var level: Logger.Level
    /// Its message.
    public var message: String
    /// Its metadata, the logger's merged with the call's.
    public var metadata: Logger.Metadata
}

/// Every record the test process's loggers have logged since the first stubbed session was made.
///
/// Tests run in parallel in one process, so a test reads only the records that name its own
/// request, by a metadata value no other test uses (its URL's path).
public enum RecordedLogs {
    /// The records logged so far whose metadata `key` is `value`, oldest first.
    public static func records(where key: String, is value: String) -> [LogRecord] {
        records.withLock { $0.filter { $0.metadata[key].map { "\($0)" } == value } }
    }

    /// Directs the process's logs here, once, before any logger it matters for is made.
    ///
    /// `LoggingSystem.bootstrap` may run once per process, and a logger keeps the handler it was
    /// made with, so a `static let` logger made before the bootstrap would never record. Every
    /// test that runs the production client makes a stubbed session first, so the session's
    /// configuration calls this, and the bootstrap happens before any client's logger exists.
    static func install() {
        _ = installed
    }

    private static let installed: Void = LoggingSystem.bootstrap { RecordingLogHandler(label: $0) }

    // Behind a Mutex: handlers log synchronously, from whichever thread the logging code runs on.
    fileprivate static let records = Mutex<[LogRecord]>([])
}

/// Appends every record, at every level, to ``RecordedLogs``.
private struct RecordingLogHandler: LogHandler {
    let label: String
    var metadata: Logger.Metadata = [:]
    var logLevel: Logger.Level = .trace

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        let record = LogRecord(
            label: label,
            level: event.level,
            message: "\(event.message)",
            metadata: metadata.merging(event.metadata ?? [:]) { $1 }
        )
        RecordedLogs.records.withLock { $0.append(record) }
    }
}
