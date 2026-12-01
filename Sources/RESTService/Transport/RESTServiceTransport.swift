import Foundation
import HTTPTypes
import Mockable
import OpenAPIRuntime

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
/// RFC 9110 sets for every transport.
/// [RESTServiceURLSession](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceurlsession)
/// sends over a `URLSession`, and
/// [RESTServiceAsyncHTTPClient](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceasynchttpclient)
/// over an AsyncHTTPClient `HTTPClient`. A test puts a `MockRESTServiceTransport`, which `@Mockable` makes in
/// debug builds, in the configuration to answer requests without a network.
///
/// A transport has no opinion on the status: a 404 or a 503 is an answer it returns like a 200,
/// and the client throws ``HTTPClientError`` or ``HTTPServerError`` for it.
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

    // A second requirement beside `send` rather than a replacement for it: a buffered exchange
    // stays one call for a mock to answer with a value, and the hundreds of tests and services
    // that stub `send` keep working. Named `stream` rather than overloading `send` on the body's
    // type, so a mock's `send(.any, body: .any)` still names one requirement. It returns once the
    // response's head arrives, and the body streams after it, so the caller decides how long the
    // transfer lives: the client reads the body inside its unit of work, and cancelling the work
    // cancels the task reading it.
    /// Sends `request` with a body read as it is sent, and returns the answer as soon as its
    /// status and header fields arrive, with a body read as it arrives.
    ///
    /// The transfer lasts as long as the returned body is read. Cancelling the task that reads it
    /// ends the transfer, and so does releasing the body before its end: the transport stops
    /// receiving it and closes or abandons the connection, so the server sees the exchange end.
    ///
    /// A request body is sent as it is read and never sent twice: a redirect that would send it
    /// again (a 307 or 308, or a 301 or 302 that keeps the method) isn't followed, and is the
    /// answer.
    ///
    /// - Parameters:
    ///   - request: The request to send, its method, target and header fields as they go out.
    ///   - body: The request's body; `nil` for none. A body of known length is sent with that
    ///     `Content-Length`; one of unknown length in chunks (RFC 9112 §7.1).
    /// - Returns: The answer, whatever its status: the response's status and header fields, its
    ///   body as it arrives, and the URL that answered, which is the last one a redirect reached.
    /// - Throws: What ``send(_:body:)`` throws, and whatever `body` throws while it is read,
    ///   unchanged. Reading the returned body throws a ``TransportFailure`` when the exchange
    ///   fails partway, such as ``TransportFailure/connectionLost`` when the connection drops
    ///   before the body's end, and `CancellationError` when the task reading it is cancelled.
    func stream(_ request: HTTPRequest, body: HTTPBody?) async throws -> RESTServiceStreamedResponse
}
