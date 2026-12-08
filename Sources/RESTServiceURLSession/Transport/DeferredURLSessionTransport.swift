import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import OpenAPIRuntime
import RESTService
import Synchronization

// The maker is constructor-injected, so it is the one registered in the container current when
// the configuration is made, and that registration holds when a request is sent later from a
// detached task, a callback or a SwiftUI `.task`. The session is data, so it goes to the maker
// where the transport is made rather than being the factory's parameter, which an injection macro
// couldn't take from `init`. The transport is made on the first request and kept, so a
// registration whose transport holds state (a circuit breaker, a connection pool) makes one per
// configuration rather than one per request.
/// The transport a configuration made from a session sends through: on the first request it makes
/// a transport for its session with the maker `Container.RESTServiceURLSessionTransport` resolved
/// to when the configuration was made, and sends every request through that transport.
final class DeferredURLSessionTransport: RESTServiceTransport {
    /// The session the made transport sends over.
    let session: URLSession
    @ConstructorInjected(Container.RESTServiceURLSessionTransport)
    private var makeTransport: @Sendable (URLSession) -> any RESTServiceTransport
    // Behind a Mutex rather than in an actor: it's read once per request, synchronously, and an
    // actor would add a hop to every send for a value that's set once. The maker runs under the
    // lock so two first requests at once make one transport; switch to an actor only if a maker
    // ever needs to await.
    private let made = Mutex<(any RESTServiceTransport)?>(nil)

    /// A transport that sends through the one transport the maker registered now makes for
    /// `session` on the first request.
    init(session: URLSession) {
        self.session = session
    }

    func send(_ request: HTTPRequest, body: Data?) async throws -> RESTServiceResponse {
        try await transport.send(request, body: body)
    }

    func stream(_ request: HTTPRequest, body: HTTPBody?) async throws -> RESTServiceStreamedResponse {
        try await transport.stream(request, body: body)
    }
}

extension DeferredURLSessionTransport {
    /// The transport made on the first request, making it now if this is the first.
    fileprivate var transport: any RESTServiceTransport {
        made.withLock { made in
            if let made {
                return made
            }
            let transport = makeTransport(session)
            made = transport
            return transport
        }
    }
}
