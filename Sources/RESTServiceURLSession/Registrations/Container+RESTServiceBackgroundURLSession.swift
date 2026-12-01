#if canImport(Darwin)
import DependencyInjection
import Foundation

// The seam tests replace: a background session can't run in a test (it needs an app's container
// and the system's daemon, and takes no URLProtocol), so a test registers a session of its own with
// the delegate it is handed, and drives that delegate through it, or calls it directly. A
// @Mockable protocol over URLSession was rejected: the delegate's work is in the callbacks
// URLSession makes, which a mock of the session wouldn't make. Unique, as the background session
// that resolves it holds the result for its own life.
extension Container {
    /// The `URLSession` a ``RESTServiceBackgroundSession`` sends over, made from a background
    /// configuration with the delegate that receives its transfers; by default
    /// `URLSession(configuration:delegate:delegateQueue:)` with no delegate queue of its own.
    ///
    /// Register another in a test to stand in for the background session, such as one whose
    /// `URLProtocol` stubs the network, made with the delegate it is handed, so the delegate hears
    /// of its transfers:
    ///
    /// ```swift
    /// Container.RESTServiceBackgroundURLSession.register { _, delegate in
    ///     let configuration = URLSessionConfiguration.ephemeral
    ///     configuration.protocolClasses = [StubProtocol.self]
    ///     return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    /// }
    /// ```
    ///
    /// A test that keeps the delegate can also hand it transfers from another session, as the
    /// system does after a relaunch, when the transfers that finish were started by an earlier
    /// process's session.
    public static let RESTServiceBackgroundURLSession = Factory { (parts: (configuration: URLSessionConfiguration, delegate: any URLSessionDelegate)) in
        URLSession(configuration: parts.configuration, delegate: parts.delegate, delegateQueue: nil)
    }
}
#endif
