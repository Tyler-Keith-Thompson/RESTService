import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import OpenAPIRuntime
import RESTService
import Synchronization

// Resolving on the first request, rather than when the configuration is made, lets a test build a
// configuration from an HTTP client with nothing registered for the transport (a test that mocks
// the client never sends), while a test that does send and forgot to register still stops as
// unregistered. It resolves in the container current when the configuration was made, as a
// constructor-injected dependency would, so an override registered there holds even when the
// request is sent later from a detached task or a server's request handler. With no container
// current then, that is `Container.default`, as for any resolve. `@LazyInjected` can't do this: it
// resolves in the container current at the first read, and its parameter can't come from `init`.
// No injection macro in DependencyInjection 1.0.29 resolves lazily in the creating container with
// a parameter from `init` (filed as DI-43), so this captures the container and resolves by hand;
// replace it with that macro once one exists.
// The resolved transport is kept, so a registration that holds state (a circuit breaker) is made
// once per configuration rather than once per request.
/// The transport a configuration made from an HTTP client sends through: on the first request it
/// resolves `Container.RESTServiceAsyncHTTPClientTransport` for its HTTP client and redirect
/// limit, in the container current when it was made, and sends every request through that
/// transport.
final class ResolvingAsyncHTTPClientTransport: RESTServiceTransport {
    /// The HTTP client the resolved transport sends over.
    let httpClient: HTTPClient
    /// The most redirects the resolved transport follows for a request.
    let maximumRedirects: Int
    private let container: Container
    // Behind a Mutex rather than in an actor: it's read once per request, synchronously, and an
    // actor would add a hop to every send for a value that's set once. The resolve runs under the
    // lock so two first requests at once make one transport; switch to an actor only if a
    // registration's closure ever needs to await.
    private let resolved = Mutex<(any RESTServiceTransport)?>(nil)

    /// A transport that sends through the one `Container.RESTServiceAsyncHTTPClientTransport`
    /// resolves for `httpClient` and `maximumRedirects` on the first request, in the container
    /// current now.
    init(httpClient: HTTPClient, maximumRedirects: Int) {
        self.httpClient = httpClient
        self.maximumRedirects = maximumRedirects
        container = Container.current
    }

    func send(_ request: HTTPRequest, body: Data?) async throws -> RESTServiceResponse {
        try await transport.send(request, body: body)
    }

    func stream(_ request: HTTPRequest, body: HTTPBody?) async throws -> RESTServiceStreamedResponse {
        try await transport.stream(request, body: body)
    }
}

extension ResolvingAsyncHTTPClientTransport {
    /// The transport the factory resolved on the first request, resolving it now if this is the
    /// first.
    fileprivate var transport: any RESTServiceTransport {
        resolved.withLock { resolved in
            if let resolved {
                return resolved
            }
            let transport = withContainer(container) {
                Container.RESTServiceAsyncHTTPClientTransport(httpClient, maximumRedirects: maximumRedirects)
            }
            resolved = transport
            return transport
        }
    }
}
