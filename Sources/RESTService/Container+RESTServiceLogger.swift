import DependencyInjection
import Logging

// A swift-log `Logger` rather than a logging protocol of RESTService's own: swift-log is already
// the API that any backend (os.Logger, a file, a test recorder) plugs into as a `LogHandler`, so a
// second abstraction over it would only be translated back into one.
extension Container {
    /// The logger the client and RESTService's operators log to; `Logger(label: "RESTService")` by
    /// default, so its records go wherever the application's `LoggingSystem.bootstrap` sends them.
    ///
    /// The client resolves the logger once, when ``RESTService`` builds it, and an operator such
    /// as
    /// ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
    /// when it is applied, each in the container current then. Records carry a request's method
    /// and host, and a response's status, never its path, query, header fields or body. Register
    /// another logger to send the records elsewhere, such as one backed by a `LogHandler` of your
    /// own:
    ///
    /// ```swift
    /// Container.RESTServiceLogger.register {
    ///     Logger(label: "network", factory: UnifiedLogHandler.init)
    /// }
    /// ```
    ///
    /// A consumer's test that resolves the real client, or applies an operator, inside
    /// `withTestContainer` must register this factory, or opt into the default logger with
    /// `Container.RESTServiceLogger.useProduction()`, as resolving an unregistered factory in a
    /// test container is a fatal error.
    public static let RESTServiceLogger = Factory {
        Logger(label: "RESTService")
    }
}
