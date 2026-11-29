import Logging
import Synchronization

/// A record a logger logged.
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

/// The records a test's own loggers logged, at every level.
///
/// A test registers ``logger(label:)`` on `Container.RESTServiceLogger` inside its
/// `withTestContainer`, so it reads only the records of the code it runs, with no process-wide
/// `LoggingSystem.bootstrap`.
public struct RecordedLogs: Sendable {
    // A class holding the Mutex, so copies of the value, and the loggers it made, share one list.
    private let storage = Storage()

    /// No records yet.
    public init() {}

    /// The records logged so far, oldest first.
    public var records: [LogRecord] {
        storage.records.withLock { $0 }
    }

    /// A logger whose every record, at every level, is appended to these records.
    ///
    /// - Parameter label: The logger's label; `"RESTService"` by default.
    public func logger(label: String = "RESTService") -> Logger {
        Logger(label: label) { [storage] in RecordingLogHandler(label: $0, storage: storage) }
    }
}

extension RecordedLogs {
    // Behind a Mutex: handlers log synchronously, from whichever thread the logging code runs on.
    fileprivate final class Storage: Sendable {
        let records = Mutex<[LogRecord]>([])
    }
}

/// Appends every record, at every level, to a ``RecordedLogs``.
private struct RecordingLogHandler: LogHandler {
    let label: String
    let storage: RecordedLogs.Storage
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
        storage.records.withLock { $0.append(record) }
    }
}
