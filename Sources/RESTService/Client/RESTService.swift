// Re-exported because the API is spelled in their types (units of work, `Container`, HTTP
// requests and responses, the clock retries wait on), so `import RESTService` is the one import a
// caller needs. Listing the products in the README's install snippet beside RESTService was
// rejected: every adopter would repeat them, and a version mismatch between their pins and this
// package's would be theirs to resolve.
@_exported import Afluent
@_exported import Clocks
@_exported import DependencyInjection
// Event alone, the element of a ServerSentEventSequence, rather than the whole of SSEService's
// EventStream module, as with HTTPBody below: its parser is the sequence's implementation.
@_exported import struct EventStream.Event
import Foundation
// The whole package, both modules: the client throws its errors, which callers catch and match
// by constant (`catch HTTPClientError.notFound`), and its field values (`HTTPFieldValue`,
// `RetryAfter`, `WWWAuthenticate`, `Allow`, `ContentRange`) are the vocabulary RESTService's own
// field types are built on.
@_exported import HTTPErrors
@_exported import HTTPTypes
import Mockable
// HTTPBody alone, with the iteration behavior its initializers take, rather than the whole of
// OpenAPIRuntime: the module's other public names (`Configuration`, `ClientError`, `ServerError`,
// `ClientTransport`) are its generated clients' vocabulary, and would crowd and shadow names in
// every file that imports RESTService.
@_exported import class OpenAPIRuntime.HTTPBody
@_exported import enum OpenAPIRuntime.IterationBehavior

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
/// A 1xx, 2xx or 3xx status arrives as a ``RESTServiceResponse``: the response's body, its
/// `HTTPResponse` and the URL it came from after any redirects. A 4xx throws `HTTPClientError`
/// and a 5xx `HTTPServerError`, each carrying the request sent, the response, its body and that
/// URL. A status outside 100 through 599 throws `HTTPServerError` too, as a 500 (RFC 9110 §15).
/// Otherwise the work throws only when no response
/// arrives: a ``RESTServiceError`` (a transport failure, an answer that isn't an HTTP response, or
/// a request that can't be sent), `CancellationError` when it is cancelled, or an error the
/// request modifier throws.
///
/// To mock the client, stub ``request(_:method:body:requestModifier:)`` alone: the named methods
/// call it, so a consumer's `get` or `post` reaches the stub. A streamed request, an upload and a
/// download each have a requirement of their own to stub.
@Mockable // Mocks are compiled out of release builds.
public protocol RESTService: Sendable {
    // It changes an HTTPRequest, the transport-neutral request, so header fields are typed
    // (`HTTPFields`) like the rest of the API; per-request transport settings (timeouts, cache
    // policy) belong on the transport instead. The body is the call's: a modifier changes the
    // method, target and header fields.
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
    /// fields are kept. A CONNECT is never sent: RFC 9110 §9.3.6 sends one to the tunnel's host
    /// and port alone, and the work can't carry a tunnel.
    ///
    /// The request goes out through the configuration's ``RESTServiceConfiguration/transport``,
    /// which may refuse a request it can't send.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to, absolute or relative to the configuration's base
    ///     URL.
    ///   - method: The request's method.
    ///   - body: The request's body; `nil` for none. Content on a GET or HEAD has no defined
    ///     meaning (RFC 9110 §9.3.1, §9.3.2), and a transport may refuse it.
    ///     A client MUST NOT send content in a TRACE
    ///     (RFC 9110 §9.3.8), so when the request sent is a TRACE, a non-empty body throws
    ///     ``RESTServiceError/invalidRequest`` and nothing is sent; an empty one is no content
    ///     (§6.4) and is sent as `nil` is. A client that sends content in an OPTIONS MUST send
    ///     a valid `Content-Type` (§9.3.7), so when the request sent is an OPTIONS, a non-empty
    ///     body without a `Content-Type` that is a valid ``MediaType`` throws
    ///     ``RESTServiceError/invalidRequest`` too.
    ///   - requestModifier: Runs on every execution, before the request is sent, given the
    ///     request built from `url`, `method` and the configuration's header fields. It may change
    ///     any of them; the method, target and header fields it returns are the ones sent.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives a ``RESTServiceResponse`` (the response's body, its `HTTPResponse` and the URL it
    ///   came from) when its status is 1xx, 2xx or 3xx. It throws:
    ///   - `HTTPClientError` for a 4xx, and `HTTPServerError` for a 5xx, carrying the request
    ///     sent, the response, its body and the URL it came from, including codes HTTPTypes
    ///     doesn't name (RFC 9110 §15 has a client treat one as its class's x00);
    ///   - `HTTPServerError` with status 500 for a status outside 100 through 599, which
    ///     RFC 9110 §15 says to handle as a 5xx, carrying the same, its response keeping the status
    ///     sent;
    ///   - ``RESTServiceError/invalidRequest`` when `url` has no scheme and the configuration no
    ///     base URL, when the request `requestModifier` returns is a CONNECT (RFC 9110 §9.3.6),
    ///     extended or not, a TRACE with a non-empty `body` (RFC 9110 §9.3.8), or an OPTIONS
    ///     with a non-empty `body` and no valid `Content-Type` (§9.3.7), or when the
    ///     transport can't send it, such as one with no host (so the modifier may supply a host
    ///     `url` lacks);
    ///   - whatever `requestModifier` throws, unchanged;
    ///   - ``RESTServiceError/transportFailed(_:request:)`` with the transport's
    ///     ``TransportFailure`` when the request fails, such as ``TransportFailure/timedOut`` or
    ///     ``TransportFailure/notSent``;
    ///   - ``RESTServiceError/notHTTPResponse`` when the answer is not an HTTP response;
    ///   - `CancellationError` when the execution is cancelled while it runs (unless
    ///     `requestModifier` throws an error of its own first, which arrives unchanged), and from
    ///     every execution after a cancellation.
    func request(
        _ url: URL,
        method: HTTPRequest.Method,
        body: Data?,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceResponse>

    // A requirement of its own, as `request` is, so a mock stubs it and the extension's spelling
    // reaches the stub. The response is handed to a closure that runs inside the work, rather than
    // returned from it: a body returned out of the work would outlive it, so cancelling the work
    // couldn't stop the transfer, and a retry couldn't read a body again. Named after Alamofire's
    // `streamRequest`; `get` and `post` overloads taking a closure were rejected, as a trailing
    // closure would then fit both the buffered spelling's request modifier and this one's
    // consumer, and calls that compile today could turn ambiguous.
    /// A request with `method` to `url`, carrying `body` as it is read, whose response
    /// `consumingResponse` reads as it arrives.
    ///
    /// The request is built, changed and checked as ``request(_:method:body:requestModifier:)``
    /// builds, changes and checks one, and goes out through the configuration's transport, which
    /// returns as soon as the response's status and header fields arrive. For a 1xx, 2xx or 3xx
    /// status, `consumingResponse` gets them and the body, and reads the body chunk by chunk as it
    /// arrives; what it returns is the work's output. The transfer lasts while `consumingResponse`
    /// runs: when it returns, any body it left unread is abandoned, and cancelling the work cancels
    /// the task reading the body, which ends the transfer. Read the body inside
    /// `consumingResponse`, and don't return or keep the response or its body: once the closure
    /// has returned, cancelling the work no longer stops the transfer.
    ///
    /// A 4xx or 5xx status throws `HTTPClientError` or `HTTPServerError` before
    /// `consumingResponse` runs, as the buffered request does. Its `HTTPError.data` holds the
    /// body's first 1 MiB (1,048,576 bytes); the rest is abandoned unread, so the error's data is
    /// the whole body only when the body is no longer than that.
    ///
    /// A HEAD response's body is empty, whatever the transport delivers (RFC 9110 §9.3.2).
    ///
    /// A body whose `iterationBehavior` is `.single` can be sent once. The first execution whose
    /// transport starts reading it sends it. Every later execution of the same work, a retry's
    /// included, throws ``RESTServiceError/invalidRequest`` as soon as its transport starts
    /// reading the body, so none of the body goes out again. An execution that fails before its
    /// transport reads the body, such as one failing with ``TransportFailure/notSent``, leaves
    /// the body whole for the next. A `.multiple` body is sent again on
    /// every execution. A transport never sends a body twice within one execution, so a redirect
    /// that would resend it is the answer, not followed.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to, absolute or relative to the configuration's base
    ///     URL.
    ///   - method: The request's method.
    ///   - body: The request's body, sent as it is read; `nil` for none. A body whose length is
    ///     known to be zero is no content (RFC 9110 §6.4), sent as `nil` is. A TRACE can't carry
    ///     content (RFC 9110 §9.3.8), so a TRACE with any other body throws
    ///     ``RESTServiceError/invalidRequest`` and sends nothing, as does an OPTIONS with any
    ///     other body and no `Content-Type` that is a valid ``MediaType`` (§9.3.7).
    ///   - requestModifier: Runs on every execution, before the request is sent, as it does for
    ///     ``request(_:method:body:requestModifier:)``.
    ///   - consumingResponse: Runs on every execution that gets a 1xx, 2xx or 3xx status, with the
    ///     response, its body as it arrives and the URL it came from.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives what `consumingResponse` returns. It throws what
    ///   ``request(_:method:body:requestModifier:)``'s work throws; whatever `consumingResponse`
    ///   and `body` throw, unchanged; and, from reading the response's body,
    ///   ``RESTServiceError/transportFailed(_:request:)`` when the exchange fails partway, such as
    ///   ``TransportFailure/connectionLost`` when the connection drops before the body's end, and
    ///   `CancellationError` when the work is cancelled.
    func streamRequest<Output: Sendable>(
        _ url: URL,
        method: HTTPRequest.Method,
        body: HTTPBody?,
        requestModifier: @escaping RequestModifier,
        consumingResponse: @escaping @Sendable (RESTServiceStreamedResponse) async throws -> Output
    ) -> any AsynchronousUnitOfWork<Output>

    // A requirement of its own, rather than an extension method built on streamRequest, so a mock
    // answers an upload with no file to read: the client looks at the file before it calls
    // streamRequest, so a mock of streamRequest alone would still need one on disk. Named after
    // URLSession's and Alamofire's `upload(…fromFile:)`, with Alamofire's POST by default.
    /// A request with `method` to `url` whose body is the file at `fileURL`, read from disk as it
    /// is sent.
    ///
    /// The file is read a chunk at a time, so it never sits in memory whole, and the request
    /// carries a `Content-Length` of the file's size when the work runs. Each execution opens the
    /// file again, so a retry sends it whole. The response's body is collected, as
    /// ``request(_:method:body:requestModifier:)`` collects it.
    ///
    /// ```swift
    /// let output = try await client.upload(url, method: .put, fromFile: recording).execute()
    /// ```
    ///
    /// The request is built, changed, checked and sent as
    /// ``streamRequest(_:method:body:requestModifier:consumingResponse:)`` sends one. Read its
    /// progress with ``Afluent/AsynchronousUnitOfWork/transferEvents()``.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to, absolute or relative to the configuration's base
    ///     URL.
    ///   - method: The request's method.
    ///   - fileURL: The file to send.
    ///   - requestModifier: Runs on every execution, before the request is sent, as it does for
    ///     ``request(_:method:body:requestModifier:)``.
    /// - Returns: Work that sends the file each time it is executed, until it is cancelled, and
    ///   gives a ``RESTServiceResponse``. It throws ``FileTransferError/fileReadNoSuchFile`` when
    ///   there is no file at `fileURL`, and ``FileTransferError/fileReadUnknown`` when it isn't a
    ///   regular file or can't be read, before anything is sent; the same errors when reading the
    ///   file fails while it is sent, or it gets shorter; and what
    ///   ``streamRequest(_:method:body:requestModifier:consumingResponse:)``'s work throws.
    func upload(
        _ url: URL,
        method: HTTPRequest.Method,
        fromFile fileURL: URL,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceResponse>

    // A requirement of its own, as `upload` is, so a mock answers a download without writing a
    // file or needing a directory to write it in.
    /// A request with `method` to `url` whose response's body is written to the file at
    /// `destination` as it arrives.
    ///
    /// The body goes to disk a chunk at a time, so it never sits in memory whole. It is written to
    /// a new file in the destination's directory and moved onto the destination once it has all
    /// arrived, replacing any file there. Until then the destination is as it was, and a download
    /// that fails, is cancelled or loses its connection removes what it wrote, so the destination
    /// never holds part of a body.
    ///
    /// ```swift
    /// let download = try await client.download(url, to: destination).execute()
    /// ```
    ///
    /// A 2xx status writes the body. A 4xx or 5xx throws `HTTPClientError` or
    /// `HTTPServerError`, with the body's first 1 MiB, as
    /// ``streamRequest(_:method:body:requestModifier:consumingResponse:)`` throws them, and writes
    /// nothing. A 1xx or 3xx (a 304 Not Modified to a conditional request, or a redirect that
    /// wasn't followed) writes nothing either, and gives a ``RESTServiceDownloadResponse`` whose
    /// ``RESTServiceDownloadResponse/fileURL`` is `nil`.
    ///
    /// The request is built, changed, checked and sent as
    /// ``streamRequest(_:method:body:requestModifier:consumingResponse:)`` sends one. Read its
    /// progress with ``Afluent/AsynchronousUnitOfWork/transferEvents()``.
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to, absolute or relative to the configuration's base
    ///     URL.
    ///   - method: The request's method.
    ///   - destination: The file to write the body to. Its directory must exist.
    ///   - requestModifier: Runs on every execution, before the request is sent, as it does for
    ///     ``request(_:method:body:requestModifier:)``.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives a ``RESTServiceDownloadResponse``. It throws
    ///   ``FileTransferError/fileWriteUnknown`` when `destination` isn't a file URL or its
    ///   directory can't be written to, before anything is sent, and when writing the body or
    ///   moving it onto the destination fails; `CancellationError` when it is cancelled, even once
    ///   the whole body has arrived, as long as the body hasn't been moved onto the destination;
    ///   and what ``streamRequest(_:method:body:requestModifier:consumingResponse:)``'s work
    ///   throws.
    func download(
        _ url: URL,
        method: HTTPRequest.Method,
        to destination: URL,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceDownloadResponse>
}
