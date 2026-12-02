import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import OpenAPIRuntime
import RESTService
import Synchronization

// Resolving on the first request, rather than when the configuration is made, lets a test build a
// configuration from a session with nothing registered for the transport (a test that mocks the
// client never sends), while a test that does send and forgot to register still stops as
// unregistered. It resolves in the container current when the configuration was made, as a
// constructor-injected dependency would, so an override registered there holds even when the
// request is sent later from a detached task, a callback or a SwiftUI `.task`. With no container
// current then, that is `Container.default`, as for any resolve. `@LazyInjected` can't do this: it
// resolves in the container current at the first read, and its parameter can't come from `init`.
// No injection macro in DependencyInjection 1.0.29 resolves lazily in the creating container with
// a parameter from `init` (filed as DI-43), so this captures the container and resolves by hand;
// replace it with that macro once one exists.
// The resolved transport is kept, so a registration that holds state (a circuit breaker, a
// connection pool) is made once per configuration rather than once per request.
/// The transport a configuration made from a session sends through: on the first request it
/// resolves `Container.RESTServiceURLSessionTransport` for its session, in the container current
/// when it was made, and sends every request through that transport.
final class ResolvingURLSessionTransport: RESTServiceTransport {
    /// The session the resolved transport sends over.
    let session: URLSession
    private let container: Container
    // Behind a Mutex rather than in an actor: it's read once per request, synchronously, and an
    // actor would add a hop to every send for a value that's set once. The resolve runs under the
    // lock so two first requests at once make one transport; switch to an actor only if a
    // registration's closure ever needs to await.
    private let resolved = Mutex<(any RESTServiceTransport)?>(nil)

    /// A transport that sends through the one `Container.RESTServiceURLSessionTransport` resolves
    /// for `session` on the first request, in the container current now.
    init(session: URLSession) {
        self.session = session
        container = Container.current
    }

    func send(_ request: HTTPRequest, body: Data?) async throws -> RESTServiceResponse {
        try await transport.send(request, body: body)
    }

    func stream(_ request: HTTPRequest, body: HTTPBody?) async throws -> RESTServiceStreamedResponse {
        try await transport.stream(request, body: body)
    }
}

extension ResolvingURLSessionTransport {
    /// The transport the factory resolved on the first request, resolving it now if this is the
    /// first.
    fileprivate var transport: any RESTServiceTransport {
        resolved.withLock { resolved in
            if let resolved {
                return resolved
            }
            let transport = withContainer(container) { Container.RESTServiceURLSessionTransport(session) }
            resolved = transport
            return transport
        }
    }
}
