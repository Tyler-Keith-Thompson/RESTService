import AsyncHTTPClient
import DependencyInjection
// Re-exported so a service that sends over AsyncHTTPClient writes one import and gets the client
// too.
@_exported import RESTService

// The HTTP client and the redirect limit are the factory's parameter, so each service sends over
// a client of its own. The scope is unique: a transport holds nothing but its client and its
// limit, and a `.cached` or `.shared` scope would keep every client it was ever handed for the
// life of the factory, past their shutdown. The parameter is a labeled tuple so a registration
// reads it by name (`register { parameters in … parameters.httpClient … }`); a struct of its own
// was rejected as one more public type that holds two values and does nothing.
extension Container {
    /// The transport that sends a client's requests over an AsyncHTTPClient `HTTPClient`,
    /// following redirects itself.
    ///
    /// ```swift
    /// var httpConfiguration = HTTPClient.Configuration()
    /// httpConfiguration.redirectConfiguration = .disallow
    /// let httpClient = HTTPClient(configuration: httpConfiguration)
    /// let transport = Container.RESTServiceAsyncHTTPClientTransport(httpClient)
    /// let client = Container.RESTService(RESTServiceConfiguration(transport: transport))
    /// ```
    ///
    /// Resolve it with `callAsFunction(_:maximumRedirects:file:line:function:)`, which takes the
    /// client and the most redirects to follow, 20 unless given. A configuration made with
    /// ``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:httpClient:maximumRedirects:)``
    /// resolves it for the `HTTPClient` and the limit it is given. It resolves on its first
    /// request, in the container that was current when the configuration was made, and keeps
    /// that transport for every later request.
    ///
    /// The `HTTPClient` is the caller's: the transport never shuts it down, so shut it down when
    /// the services sending over it are done. Its configuration decides what AsyncHTTPClient
    /// decides: the connect, read and write timeouts, TLS, proxies and the HTTP version. Its
    /// `redirectConfiguration` must be `.disallow`, so that AsyncHTTPClient hands every redirect
    /// to the transport; one that follows redirects follows them first, by AsyncHTTPClient's own
    /// rules, and the transport sees only the answer at the end. `HTTPClient.shared` follows
    /// redirects, so it suits only code that never meets one. The transport sets no deadline of
    /// its own, so a request with no timeout configured waits until the server answers or the
    /// work is cancelled.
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
    /// **Redirects.** The transport follows a 301, 302, 303, 307 or 308 whose `Location` it can
    /// read, resolved against the URL that answered, and the redirect keeps that URL's fragment
    /// when the `Location` has none (RFC 9110 §10.2.2). The response's
    /// ``/RESTService/RESTServiceResponse/url`` is the URL of the last request sent: the one the
    /// last redirect reached, fragment included, or the request's own. What each redirect sends
    /// follows RFC 9110 §15.4:
    ///
    /// - A 301 or 302 answering a POST, and a 303 answering anything but GET or HEAD, make a GET with no
    ///   body, and without the content-specific fields: `Content-Encoding`, `Content-Language`,
    ///   `Content-Location`, `Content-Type`, `Content-Length`, `Digest` and `Last-Modified`.
    /// - A 307 or 308, or a 301 or 302 answering anything but a POST, keeps the method, the body
    ///   and the content-specific fields.
    /// - A redirect that leaves the origin of the URL that answered it removes every field the
    ///   request was sent with, and any `Authorization`, `Proxy-Authorization` or `Cookie`, but
    ///   the content-specific fields. A field once removed stays removed for the rest of the
    ///   redirects, back within the origin too.
    ///
    /// A 300, 304 or 305, a redirect with no `Location` or one that can't be read, and one from an
    /// `http` or `https` URL to a Unix domain socket, aren't followed: each is the answer. So is a
    /// redirect that would send a streamed body again (a 307 or 308, or a 301 or 302 answering
    /// anything but a POST), since the body was read as it was sent; one that makes a GET is
    /// followed. Each redirect's body is read and dropped before the next request. Past the most
    /// redirects the transport follows, as in a redirect cycle, it throws
    /// ``/RESTService/TransportFailure/other``; with a limit of 0 every redirect is the answer.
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
    ///   a response that couldn't be parsed, more redirects than the limit, or `cancelled` when
    ///   the client was shut down with the request out.
    ///
    /// When the task sending the request is cancelled, it throws `CancellationError`, whatever
    /// AsyncHTTPClient failed with as it stopped.
    ///
    /// Tests resolve the real transport with `useProduction()` over a client that reaches a
    /// server the test runs, or register a `MockRESTServiceTransport` for every client with
    /// `register { _ in mock }`. A mock that answers streamed requests stubs
    /// ``/RESTService/RESTServiceTransport/stream(_:body:)`` as well as `send`.
    public static let RESTServiceAsyncHTTPClientTransport = Factory(scope: .unique) { (parameters: (httpClient: HTTPClient, maximumRedirects: Int)) in
        _AsyncHTTPClientTransport(client: parameters.httpClient, maximumRedirects: parameters.maximumRedirects) as RESTServiceTransport
    }
}

// The factory's own `callAsFunction` takes the tuple, which reads poorly at a call site and has no
// default, so this spelling takes the client and the limit as arguments, with the limit
// defaulted.
extension ParameterizedSyncFactory where Parameter == (httpClient: HTTPClient, maximumRedirects: Int), Dependency == any RESTServiceTransport {
    /// The transport ``DependencyInjection/Container/RESTServiceAsyncHTTPClientTransport``
    /// resolves for `httpClient`, following at most `maximumRedirects` redirects for each
    /// request.
    ///
    /// - Parameters:
    ///   - httpClient: The client requests go over, whose `redirectConfiguration` is `.disallow`.
    ///   - maximumRedirects: The most redirects a request follows; 20 by default, the Fetch
    ///     standard's limit. With 0 or less, every redirect is the answer.
    ///   - file: The file that resolves the transport, for DependencyInjection's diagnostics.
    ///   - line: The line that resolves it.
    ///   - function: The function that resolves it.
    /// - Returns: The transport.
    public func callAsFunction(
        _ httpClient: HTTPClient,
        maximumRedirects: Int = 20,
        file: String = #file,
        line: UInt = #line,
        function: String = #function
    ) -> any RESTServiceTransport {
        self((httpClient: httpClient, maximumRedirects: maximumRedirects), file: file, line: line, function: function)
    }
}
