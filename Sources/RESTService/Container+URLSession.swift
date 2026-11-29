import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The session is a factory of its own rather than a parameter of `Container.RESTService`:
// DependencyInjection 1.0.21 has no parameterized factories, and a factory returning a function of
// the session would make every registration, mocks included, spell that function out.
extension Container {
    /// The session the default ``RESTService/RESTService`` sends its requests over;
    /// `URLSession.shared` unless registered otherwise.
    ///
    /// Register a configured session to use it for every client resolved in that container from
    /// then on. The factory is resolved again for each client, so build the session once, outside
    /// the closure, and register a closure that returns it:
    ///
    /// ```swift
    /// let session = URLSession(configuration: configuration)
    /// Container.urlSession.register { session }
    /// ```
    ///
    /// A closure that builds the session itself would give every client a session of its own.
    /// A client keeps the session it was resolved with. For a service whose requests need a session
    /// of their own, see <doc:RESTService#Sessions-for-one-service>.
    public static let urlSession = Factory { URLSession.shared }
}
