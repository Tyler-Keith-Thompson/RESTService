import Foundation
import HTTPTypes
import Mockable

// Modeled on swift-openapi-runtime's `ClientTransport`: one call that sends a request and its body
// and returns the raw answer. Named for this package rather than `ClientTransport`, which would be
// ambiguous wherever OpenAPIRuntime is imported too. It returns the answer whatever its status, so
// the client, not each transport, classifies 4xx and 5xx, drops a HEAD response's body and logs.
//
// The requirement is `async throws`, not a unit of work as the client's methods return. The
// transport is the layer below the service, and the client already wraps each call in a
// `DeferredTask`, so the call stays lazy and each execution sends again; swift-openapi-runtime's
// `ClientTransport.send` is `async throws` too. A unit of work here would also invite a mock that
// returns one shared `DeferredTask` from every call, which, once a caller cancels it, throws
// `CancellationError` for every later request without running.
/// The way a ``RESTService/RESTService`` client reaches the network: it sends one HTTP request and
/// returns the answer.
///
/// A client sends every request through the transport in its
/// ``RESTServiceConfiguration/transport``, built from what the client does first: the URL resolved
/// against the base URL, the default header fields, the request modifier's changes, and the checks
/// RFC 9110 sets for every transport. ``DependencyInjection/Container/RESTServiceURLSessionTransport`` builds
/// the default transport. A test registers a `MockRESTServiceTransport`, which `@Mockable` makes in
/// debug builds, to answer requests without a network.
///
/// A transport has no opinion on the status: a 404 or a 503 is an answer it returns like a 200,
/// and the client throws ``HTTPClientError`` or ``HTTPServerError`` for it.
///
/// Two configurations compare their transports by value when the transport is `Hashable`, by
/// identity when it is a class, and by type otherwise, so make a transport that is a value type
/// `Hashable` to tell its instances apart.
@Mockable // Mocks are compiled out of release builds.
public protocol RESTServiceTransport: Sendable {
    /// Sends `request` with `body` and returns the answer.
    ///
    /// - Parameters:
    ///   - request: The request to send, its method, target and header fields as they go out.
    ///   - body: The request's body; `nil` for none.
    /// - Returns: The answer, whatever its status: the response's status and header fields, its
    ///   body, and the URL that answered, which is the last one a redirect reached.
    /// - Throws: A ``TransportFailure`` when the exchange fails, saying whether the request may
    ///   have reached the server; ``RESTServiceError/invalidRequest`` when this transport can't
    ///   send `request`, and sends nothing; ``RESTServiceError/notHTTPResponse`` when the answer
    ///   isn't an HTTP response; and `CancellationError` when the task sending it is cancelled.
    func send(_ request: HTTPRequest, body: Data?) async throws -> RESTServiceResponse
}
