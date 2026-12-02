#if canImport(Darwin)
import DependencyInjection
import Foundation

// The seam tests replace: a background session can't run in a test (it needs an app's container
// and the system's daemon, and takes no URLProtocol), so a test registers a maker of its own that
// makes a session with the delegate it is handed, and drives that delegate through it, or calls it
// directly. A @Mockable protocol over URLSession was rejected: the delegate's work is in the
// callbacks URLSession makes, which a mock of the session wouldn't make.
// The factory gives a function that makes the session, rather than taking the configuration and
// delegate as its parameter: they are made with each background session, so a parameter would have
// to be resolved by hand there, where an injection macro can't supply it. Unique, as the delegate
// that resolves it holds the result for its own life.
extension Container {
    /// What makes the `URLSession` a ``RESTServiceBackgroundSession`` sends over, from a background
    /// configuration and the delegate that receives its transfers; by default
    /// `URLSession(configuration:delegate:delegateQueue:)` with no delegate queue of its own.
    ///
    /// Register another in a test to stand in for the background session, such as one that makes
    /// a session whose `URLProtocol` stubs the network, made with the delegate it is handed, so the
    /// delegate hears of its transfers:
    ///
    /// ```swift
    /// Container.RESTServiceBackgroundURLSession.register {
    ///     { _, delegate in
    ///         let configuration = URLSessionConfiguration.ephemeral
    ///         configuration.protocolClasses = [StubProtocol.self]
    ///         return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    ///     }
    /// }
    /// ```
    ///
    /// A test that keeps the delegate can also hand it transfers from another session, as the
    /// system does after a relaunch, when the transfers that finish were started by an earlier
    /// process's session.
    public static let RESTServiceBackgroundURLSession = Factory {
        { configuration, delegate in
            URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        } as @Sendable (URLSessionConfiguration, any URLSessionDelegate) -> URLSession
    }
}
#endif
