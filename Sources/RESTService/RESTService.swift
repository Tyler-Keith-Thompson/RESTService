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
/// requests over the session ``DependencyInjection/Container/urlSession`` resolves to. Nothing is
/// sent until the returned work is executed, and each execution that isn't cancelled sends the
/// request again, so callers compose retries and timeouts onto it with Afluent's operators.
///
/// Cancellation is permanent for a unit of work. An execution cancelled while its request is in
/// flight throws `URLError(.cancelled)`, and every later execution of the same work throws
/// `CancellationError` without sending anything. A timeout cancels the work it wraps in the same
/// way. So after a cancellation or a timeout, call `get` again for fresh work. To retry requests
/// that time out, build each attempt's work and its timeout inside the work being retried, so
/// every retry gets fresh work:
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
@Mockable // Mocks are compiled out of release builds.
public protocol RESTService: Sendable {
    // It changes an HTTPRequest rather than a URLRequest so header fields are typed (`HTTPFields`)
    // like the rest of the API; per-request URLRequest settings (timeouts, cache policy) belong on
    // the session's configuration instead.
    /// A closure that changes a request before it is sent, such as one adding header fields.
    typealias RequestModifier = @Sendable (HTTPRequest) async throws -> HTTPRequest

    /// A GET request to `url`, changed by `requestModifier` before it is sent.
    ///
    /// The request targets the URL's scheme, host, port, path and query; a fragment and any
    /// credentials in the URL are not sent (set an `Authorization` field in `requestModifier`).
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - requestModifier: Runs on every execution, before the request is sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws `URLError(.badURL)` when `url` has no
    ///   scheme, or when the request `requestModifier` returns has no scheme or host (so the
    ///   modifier may supply a host `url` lacks); whatever `requestModifier` throws; the session's
    ///   `URLError` when the request fails, which is `URLError(.cancelled)` when the execution is
    ///   cancelled while the request is in flight; `URLError(.badServerResponse)` when the answer
    ///   is not an HTTP response; and `CancellationError` from every execution after a
    ///   cancellation.
    func get(_ url: URL, requestModifier: @escaping RequestModifier) -> any AsynchronousUnitOfWork<Response>
}

extension RESTService {
    /// A GET request to `url`, sent unchanged.
    ///
    /// - Parameter url: The URL to send the request to.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives the response, whatever its status. It throws as ``get(_:requestModifier:)`` does.
    public func get(_ url: URL) -> any AsynchronousUnitOfWork<Response> {
        get(url, requestModifier: { $0 })
    }
}
