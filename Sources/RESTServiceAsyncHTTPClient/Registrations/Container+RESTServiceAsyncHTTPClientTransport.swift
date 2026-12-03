import AsyncHTTPClient
import DependencyInjection
// Re-exported so a service that sends over AsyncHTTPClient writes one import and gets the client
// too.
@_exported import RESTService

// The HTTP client is the factory's parameter, so each service sends over a client of its own. The
// scope is unique: a transport holds nothing but its client, and a `.cached` or `.shared` scope
// would keep every client it was ever handed for the life of the factory, past their shutdown.
extension Container {
    /// The transport that sends a client's requests over an AsyncHTTPClient `HTTPClient`.
    ///
    /// ```swift
    /// let transport = Container.RESTServiceAsyncHTTPClientTransport(httpClient)
    /// let client = Container.RESTService(RESTServiceConfiguration(transport: transport))
    /// ```
    ///
    /// A configuration made with
    /// ``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:httpClient:)`` resolves it
    /// for the `HTTPClient` it is given. It resolves on its first request, in the container that
    /// was current when the configuration was made, and keeps that transport for every later
    /// request.
    ///
    /// The `HTTPClient` is the caller's: the transport never shuts it down, so shut it down when
    /// the services sending over it are done, or use `HTTPClient.shared`, which needs none. Its
    /// configuration decides what AsyncHTTPClient decides: the connect, read and write timeouts,
    /// TLS, proxies, the HTTP version and redirects. The transport sets no deadline of its own, so
    /// a request with no timeout configured waits until the server answers or the work is
    /// cancelled.
    ///
    /// **What it can send.** A URL whose scheme is `http`, `https`, `http+unix` or `https+unix`.
    /// The last two name a Unix domain socket in the authority, as
    /// `URL(httpURLWithSocketPath:uri:)` writes it. A `nil` body and an empty one are sent alike,
    /// as no content.
    ///
    /// **What it can't send.** It throws ``/RESTService/RESTServiceError/invalidRequest`` and
    /// sends nothing for a request with any other scheme, no scheme, an empty authority
    /// (`https:///users`) or no path, an OPTIONS request for `*`, a header field whose value holds
    /// a control character other than a tab, a TRACE with a body (RFC 9110 §9.3.8), and a CONNECT,
    /// whose request-target is a host and port alone (RFC 9110 §9.3.6).
    ///
    /// **Failures.** AsyncHTTPClient's and SwiftNIO's errors become a
    /// ``/RESTService/TransportFailure``, by whether the request may have reached the server:
    ///
    /// - ``/RESTService/TransportFailure/notSent``: no connection was made, so no byte of the
    ///   request left. `HTTPClientError`'s `connectTimeout`, `getConnectionFromPoolTimeout`,
    ///   `tlsHandshakeTimeout`, `socksHandshakeTimeout`, `httpProxyHandshakeTimeout`,
    ///   `proxyAuthenticationRequired`, `invalidProxyResponse` and `alreadyShutdown`;
    ///   `NIOConnectionError` (the host's name didn't resolve, or every address refused);
    ///   `ChannelError.connectTimeout`; and a socket's `ECONNREFUSED` or `ENOENT` (no socket file).
    /// - ``/RESTService/TransportFailure/timedOut``: `readTimeout`, `writeTimeout`,
    ///   `deadlineExceeded` and a socket's `ETIMEDOUT`.
    /// - ``/RESTService/TransportFailure/connectionLost``: `remoteConnectionClosed`; `ChannelError`'s
    ///   `ioOnClosedChannel`, `alreadyClosed`, `outputClosed`, `inputClosed` and `eof`; and a
    ///   socket's `ECONNRESET`, `ECONNABORTED`, `EPIPE` and `ENOTCONN`.
    /// - ``/RESTService/TransportFailure/other``: everything else, such as a failed TLS handshake,
    ///   a response that couldn't be parsed, a redirect limit or cycle, or `cancelled` when the
    ///   client was shut down with the request out.
    ///
    /// When the task sending the request is cancelled, it throws `CancellationError`, whatever
    /// AsyncHTTPClient failed with as it stopped.
    ///
    /// **Redirects.** The `HTTPClient`'s redirect configuration decides whether a redirect is
    /// followed, and the response's ``/RESTService/RESTServiceResponse/url`` is the URL of the
    /// last request it sent: the one the last redirect reached, or the request's own. A redirect
    /// the client doesn't follow is the answer. Following one, AsyncHTTPClient keeps every field
    /// the request was sent with, except that a redirect to another origin loses `Origin`,
    /// `Cookie`, `Authorization` and `Proxy-Authorization`, the fields RFC 9110 §15.4 names, and
    /// one that makes a GET (a 303, or a 301 or 302 answering a POST, unless the client's
    /// configuration keeps the method) loses the body, `Content-Length` and `Content-Type`.
    ///
    /// Tests resolve the real transport with `useProduction()` over a client that reaches a
    /// server the test runs, or register a `MockRESTServiceTransport` for every client with
    /// `register { _ in mock }`. A mock that answers streamed requests stubs
    /// ``/RESTService/RESTServiceTransport/stream(_:body:)`` as well as `send`.
    public static let RESTServiceAsyncHTTPClientTransport = Factory(scope: .unique) { (httpClient: HTTPClient) in
        _AsyncHTTPClientTransport(client: httpClient) as RESTServiceTransport
    }
}
