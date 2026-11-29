// Re-exported because the API is spelled in their types (units of work, `Container`, HTTP
// requests and responses, the clock retries wait on), so `import RESTService` is the one import a
// caller needs. Listing the products in the README's install snippet beside RESTService was
// rejected: every adopter would repeat them, and a version mismatch between their pins and this
// package's would be theirs to resolve.
@_exported import Afluent
@_exported import Clocks
@_exported import DependencyInjection
import Foundation
@_exported import HTTPTypes
import Mockable

/// An HTTP client whose requests are lazy units of work.
///
/// Resolve the default client from ``DependencyInjection/Container/RESTService``, passing the
/// ``RESTServiceConfiguration`` it sends its requests with. Every
/// request goes through ``request(_:method:body:requestModifier:)``, which takes any method,
/// standard or extension; ``get(_:requestModifier:)``, ``post(_:body:requestModifier:)`` and the
/// other methods named in RFC 9110 call it. Nothing is sent until the returned work is executed,
/// and each execution that isn't cancelled sends the request again, so callers compose retries
/// and timeouts onto it with Afluent's operators.
///
/// Cancellation is permanent for a unit of work. An execution cancelled while its request is in
/// flight throws `CancellationError`, and so does every later execution of the same work, without
/// sending anything. A timeout cancels the work it wraps in the same
/// way. So after a cancellation or a timeout, make the request again for fresh work. To retry
/// requests that time out, build each attempt's work and its timeout inside the work being
/// retried, so every retry gets fresh work:
///
/// ```swift
/// let work = DeferredTask { try await client.get(url).timeout(.seconds(10)).execute() }
///     .retry(2)
/// ```
///
/// `.retry(n).timeout(t)` retries failures under one timeout that bounds every attempt together.
/// `.timeout(t).retry(n)` retries nothing after a timeout: the retry runs the cancelled work
/// again, which throws `CancellationError` at once.
///
/// A 1xx, 2xx or 3xx status arrives as the work's ``Output``: the response's body and its
/// `HTTPResponse`. A 4xx throws ``HTTPClientError`` and a 5xx ``HTTPServerError``, each carrying
/// the request sent, the response and its body. Otherwise the work throws only when no response
/// arrives: a ``RESTServiceError`` (a transport failure, an answer that isn't an HTTP response, or
/// a request that can't be sent), `CancellationError` when it is cancelled, or an error the
/// request modifier throws.
///
/// To mock the client, stub ``request(_:method:body:requestModifier:)`` alone: the named methods
/// call it, so a consumer's `get` or `post` reaches the stub.
@Mockable // Mocks are compiled out of release builds.
public protocol RESTService: Sendable {
    // A tuple rather than a type of its own: it pairs two values the caller destructures
    // (`let (data, response) = try await work.execute()`), the shape HTTPTypesFoundation's
    // `URLSession.data(for:)` returns, and has no behavior a type would hold.
    /// What a request gives: the response's body, empty for a HEAD, and its status and header
    /// fields.
    typealias Output = (data: Data, response: HTTPResponse)

    // It changes an HTTPRequest rather than a URLRequest so header fields are typed
    // (`HTTPFields`) like the rest of the API; per-request URLRequest settings (timeouts, cache
    // policy) belong on the session's configuration instead. The body is the call's: a modifier
    // changes the method, target and header fields.
    /// A closure that changes a request before it is sent, such as one adding header fields.
    ///
    /// It runs on every execution of the work and every retry attempt, so a retry sends a request
    /// built afresh: a modifier that reads a token each time sends the current one.
    ///
    /// ```swift
    /// client.get(url) {
    ///     var request = $0
    ///     request.headerFields[.accept] = "application/json"
    ///     request.headerFields[.authorization] = "Bearer \(await tokens.current)"
    ///     return request
    /// }
    /// ```
    typealias RequestModifier = @Sendable (HTTPRequest) async throws -> HTTPRequest

    // The one requirement, so a mock stubs one function and every named method reaches it. A
    // requirement per method, as the concept has, was rejected: a mock would need each one
    // stubbed, and an extension method would have nowhere to go. Named after Alamofire's
    // `request(_:method:)`; `send(_:to:)` was rejected as less familiar.
    /// A request with `method` to `url`, carrying `body`, changed by `requestModifier` before it
    /// is sent.
    ///
    /// The request targets the URL's scheme, host, port, path and query; a fragment and any
    /// credentials in the URL are not sent (set an `Authorization` field in `requestModifier`).
    /// A URL without a scheme resolves against the configuration's
    /// ``RESTServiceConfiguration/baseURL``, and a request to the base's origin (or any request,
    /// with no base) starts with the configuration's ``RESTServiceConfiguration/headerFields``,
    /// unless it is a TRACE. A TRACE's response echoes the request, and RFC 9110 §9.3.8 says a
    /// client MUST NOT generate fields with sensitive data in one, so it starts with none, and
    /// when `requestModifier` turns another method into TRACE, every default it was handed and
    /// still returns, name and value alike, is removed; fields it set itself are sent.
    /// The method is sent as given, so an extension method such as `PURGE`
    /// (`HTTPRequest.Method("PURGE")`) reaches the server unchanged.
    ///
    /// A HEAD response has no content (RFC 9110 §9.3.2), so when the request sent is a HEAD, the
    /// response's body is empty even if the transport delivers bytes; its status and header
    /// fields are kept. A CONNECT request is sent to the URL's path, as other methods are, rather
    /// than to the authority alone as a proxy expects, and its response arrives like any other;
    /// the work can't carry a tunnel.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to, absolute or relative to the configuration's base
    ///     URL.
    ///   - method: The request's method.
    ///   - body: The request's body; `nil` for none. URLSession sends a `nil` body and an empty one alike. Content on a GET or HEAD
    ///     has no defined meaning (RFC 9110 §9.3.1, §9.3.2), and URLSession refuses a GET with a
    ///     non-empty body: the work throws ``RESTServiceError/transportFailed(_:request:)`` with
    ///     `URLError(.dataLengthExceedsMaximum)`. A client MUST NOT send content in a TRACE
    ///     (RFC 9110 §9.3.8), so when the request sent is a TRACE, a non-empty body throws
    ///     ``RESTServiceError/invalidRequest`` and nothing is sent; an empty one is no content
    ///     (§6.4) and is sent as `nil` is.
    ///   - requestModifier: Runs on every execution, before the request is sent, given the
    ///     request built from `url`, `method` and the configuration's header fields. It may change
    ///     any of them; the method, target and header fields it returns are the ones sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response's body and `HTTPResponse` when its status is 1xx, 2xx or 3xx (or
    ///   outside 100 through 599, which has no class). It throws:
    ///   - ``HTTPClientError`` for a 4xx, and ``HTTPServerError`` for a 5xx, carrying the request
    ///     sent, the response and its body, including codes HTTPTypes doesn't name (RFC 9110 §15
    ///     has a client treat one as its class's x00);
    ///   - ``RESTServiceError/invalidRequest`` when `url` has no scheme and the configuration no
    ///     base URL, or when the request `requestModifier` returns has no scheme, host or path (so
    ///     the modifier may supply a host `url` lacks), is an OPTIONS request for `*`, or is an
    ///     extended CONNECT (one with `extendedConnectProtocol` set, such as a WebSocket
    ///     handshake), none of which URLSession can send as a data task, or is a TRACE with a
    ///     non-empty `body` (RFC 9110 §9.3.8);
    ///   - whatever `requestModifier` throws, unchanged;
    ///   - ``RESTServiceError/transportFailed(_:request:)`` with the session's `URLError` when the request
    ///     fails, such as `URLError(.timedOut)` or `URLError(.notConnectedToInternet)`;
    ///   - ``RESTServiceError/notHTTPResponse`` when the answer is not an HTTP response;
    ///   - `CancellationError` when the execution is cancelled while it runs (unless
    ///     `requestModifier` throws an error of its own first, which arrives unchanged), and from
    ///     every execution after a cancellation.
    func request(
        _ url: URL,
        method: HTTPRequest.Method,
        body: Data?,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<Output>
}
