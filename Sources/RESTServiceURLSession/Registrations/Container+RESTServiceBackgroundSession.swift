#if canImport(Darwin)
import DependencyInjection
import Foundation
import RESTService

// Cached per configuration, and so per identifier, as a configuration is equal to any other with
// its identifier: Apple leaves a second session with an identifier in one process undefined, and a
// session made again on every resolution would hand an earlier launch's transfers to whichever one
// the system picked. The cache holds the session for the life of the factory, which is what a
// background session needs, since the system may deliver its events at any time.
extension Container {
    /// The ``RESTServiceBackgroundSession`` for a background session configuration, one per
    /// identifier.
    ///
    /// The first resolution for an identifier makes the session from that configuration, with the
    /// logger ``/RESTService/DependencyInjection/Container/RESTServiceLogger`` resolves to then; every later one in the same
    /// container gets that session, whatever else its configuration sets.
    ///
    /// ```swift
    /// extension Container {
    ///     static let backgroundTransfers = Factory { () throws -> any RESTServiceBackgroundSession in
    ///         let configuration = URLSessionConfiguration.background(withIdentifier: "com.example.transfers")
    ///         configuration.sessionSendsLaunchEvents = true
    ///         return Container.RESTServiceBackgroundSession(try BackgroundSessionConfiguration(configuration))
    ///     }
    /// }
    /// ```
    ///
    /// Resolve it in the container the app runs in, at launch or where the system says it has
    /// events for the session (see ``RESTServiceBackgroundSession/eventsDelivered()``), so it
    /// exists to receive an earlier launch's transfers.
    ///
    /// Tests register a `MockRESTServiceBackgroundSession` with `register { _ in mock }`, or
    /// resolve the real session with `useProduction()`, a logger registered on
    /// ``/RESTService/DependencyInjection/Container/RESTServiceLogger``, and a session registered on
    /// ``RESTServiceBackgroundURLSession``.
    public static let RESTServiceBackgroundSession = Factory(scope: .cached) { (configuration: BackgroundSessionConfiguration) in
        _RESTServiceBackgroundSession(configuration: configuration, logger: Container.RESTServiceLogger()) as RESTServiceBackgroundSession
    }
}
#endif
