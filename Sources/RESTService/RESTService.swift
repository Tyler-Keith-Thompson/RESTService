// Re-exported because the API is spelled in their types (units of work, `Container`, HTTP
// requests and responses), so `import RESTService` is the one import a caller needs. Listing the
// three products in the README's install snippet beside RESTService was rejected: every adopter
// would repeat them, and a version mismatch between their pins and this package's would be theirs
// to resolve.
@_exported import Afluent
@_exported import DependencyInjection
import Foundation
@_exported import HTTPTypes
import Mockable

/// An HTTP client whose requests are lazy units of work.
///
/// Resolve the default client from ``DependencyInjection/Container/RESTService``; it sends its
/// requests over the session ``DependencyInjection/Container/urlSession`` resolves to. Every
/// request goes through ``request(_:method:body:requestModifier:)``, which takes any method,
/// standard or extension; ``get(_:requestModifier:)``, ``post(_:body:requestModifier:)`` and the
/// other methods named in RFC 9110 call it. Nothing is sent until the returned work is executed,
/// and each execution that isn't cancelled sends the request again, so callers compose retries
/// and timeouts onto it with Afluent's operators.
///
/// Cancellation is permanent for a unit of work. An execution cancelled while its request is in
/// flight throws `URLError(.cancelled)`, and every later execution of the same work throws
/// `CancellationError` without sending anything. A timeout cancels the work it wraps in the same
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
/// Every status, 2xx or not, arrives as a ``Response``. The work throws only when no response
/// arrives: a transport failure from the session (a `URLError`), a URL that can't form an HTTP
/// request, or an error the request modifier throws.
///
/// To mock the client, stub ``request(_:method:body:requestModifier:)`` alone: the named methods
/// call it, so a consumer's `get` or `post` reaches the stub.
@Mockable // Mocks are compiled out of release builds.
public protocol RESTService: Sendable {
    // It changes an HTTPRequest rather than a URLRequest so header fields are typed (`HTTPFields`)
    // like the rest of the API; per-request URLRequest settings (timeouts, cache policy) belong on
    // the session's configuration instead.
    /// A closure that changes a request before it is sent, such as one adding header fields.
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
    ///   - url: The URL to send the request to.
    ///   - method: The request's method.
    ///   - body: The request's body; `nil` sends none. URLSession sends a `nil` body and an empty
    ///     one alike. Content on a GET or HEAD has no defined meaning (RFC 9110 §9.3.1, §9.3.2),
    ///     and URLSession refuses a GET with a non-empty body: the work throws
    ///     `URLError(.dataLengthExceedsMaximum)`.
    ///   - requestModifier: Runs on every execution, before the request is sent. It may change
    ///     the method too; the method it returns is the one sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws `URLError(.badURL)` when `url` has no
    ///   scheme, or when the request `requestModifier` returns has no scheme, host or path (so the
    ///   modifier may supply a host `url` lacks), is an OPTIONS request for `*`, or is an extended
    ///   CONNECT (one with `extendedConnectProtocol` set, such as a WebSocket handshake), none of
    ///   which URLSession can send as a data task; whatever `requestModifier` throws; the session's `URLError` when the
    ///   request fails, which is `URLError(.cancelled)` when the execution is cancelled while the
    ///   request is in flight; `URLError(.badServerResponse)` when the answer is not an HTTP
    ///   response; and `CancellationError` from every execution after a cancellation.
    func request(
        _ url: URL,
        method: HTTPRequest.Method,
        body: Data?,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<Response>
}
