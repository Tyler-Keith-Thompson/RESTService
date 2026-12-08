import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
// Re-exported so a service that sends over URLSession writes one import and gets the client too.
@_exported import RESTService

// The factory gives a function that makes the transport for a session, rather than taking the
// session as its parameter: each service sends over a session of its own, which a configuration
// is made with, and an injection macro can't take a parameter from `init`. The session goes to
// the maker where the transport is made. Unique, as the maker holds nothing, and each
// configuration that resolves it keeps the transport it makes.
extension Container {
    /// What makes the transport that sends a client's requests over a `URLSession`.
    ///
    /// ```swift
    /// let makeTransport = Container.RESTServiceURLSessionTransport()
    /// let transport = makeTransport(URLSession(configuration: .ephemeral))
    /// let client = Container.RESTService(RESTServiceConfiguration(transport: transport))
    /// ```
    ///
    /// A configuration made with
    /// ``RESTService/RESTServiceConfiguration/init(baseURL:headerFields:userAgent:session:)``
    /// resolves it as it is made, in the container current then, and on its first request makes
    /// the transport for the session it is given, `URLSession.shared` by default. It keeps that
    /// transport for every later request.
    ///
    /// The session's configuration decides what a `URLSession` decides, such as timeouts and
    /// caching (its `urlCache` and `requestCachePolicy`; see <doc:SendingOverURLSession>). Each
    /// request is built with the default cache policy and timeout, so the configuration's apply.
    ///
    /// **User-Agent.** A `URLSession` adds a `User-Agent` to a request that has none: the one in
    /// its configuration's `httpAdditionalHeaders`, or else the system's. A request's own replaces
    /// it, the client's ``/RESTService/RESTServiceConfiguration/userAgent`` included. So with a
    /// `userAgent` of `nil` the session's is sent, and no request over a `URLSession` goes without
    /// one.
    ///
    /// **What it can't send.** It throws ``/RESTService/RESTServiceError/invalidRequest`` and
    /// sends nothing for a request with no scheme, an empty authority (`https:///users`) or no
    /// path, an OPTIONS request for `*`, and a CONNECT, whose request-target is a host and port
    /// alone (RFC 9110 §9.3.6), which a `URLSession` can't send. A `nil` body and an empty one are
    /// sent alike. URLSession refuses a GET with a non-empty body, which fails as
    /// ``/RESTService/TransportFailure/other``.
    ///
    /// **TRACE and stored cookies.** RFC 9110 §9.3.8 says a client "MUST NOT generate fields in a
    /// TRACE request containing sensitive data that might be disclosed by the response", and
    /// names stored cookies. On Apple platforms a TRACE is sent with `httpShouldHandleCookies`
    /// off, so the session adds none of the cookies its `httpCookieStorage` holds, at the first
    /// request or any redirect. A `Cookie` the request sets
    /// itself is still sent. On Linux, swift-corelibs-foundation adds the stored cookies whatever
    /// the request says, so a TRACE to a URL the storage holds cookies for throws
    /// ``/RESTService/RESTServiceError/invalidRequest`` and sends nothing, unless the session's
    /// configuration sets `httpShouldSetCookies` to `false`.
    ///
    /// **Failures.** A `URLError` becomes a ``/RESTService/TransportFailure``.
    /// ``/RESTService/TransportFailure/notSent`` is a code Apple documents as no connection made:
    /// `cannotFindHost`, `dnsLookupFailed`, `cannotConnectToHost`, `notConnectedToInternet`,
    /// `dataNotAllowed`, `internationalRoamingOff` and `callIsActive`.
    /// ``/RESTService/TransportFailure/timedOut`` is `timedOut`,
    /// ``/RESTService/TransportFailure/connectionLost`` is `networkConnectionLost`, and every
    /// other code is ``/RESTService/TransportFailure/other``. `cancelled` is `CancellationError`
    /// when the task sending the request was cancelled, and
    /// ``/RESTService/TransportFailure/other`` when it wasn't (the session was invalidated). An
    /// answer that isn't an `HTTPURLResponse` throws
    /// ``/RESTService/RESTServiceError/notHTTPResponse``.
    ///
    /// **Redirects.** The session follows redirects itself, and the response's URL is the last
    /// one reached. RFC 9110 §15.4 says a client following one SHOULD remove "Resource-specific
    /// header fields, including (but not limited to) Referer, Origin, Authorization, and Cookie",
    /// and should consider removing the fields the caller added "where there are security
    /// implications". So a redirect to an origin other than that of the URL that answered with it
    /// loses every field the request was sent with (the defaults and the request modifier's
    /// alike) and any `Authorization`, `Proxy-Authorization` or `Cookie`, whatever set it. The
    /// `User-Agent` stays, as it names the client rather than the resource and RFC 9110 §10.1.5
    /// asks for one in each request, and so do the fields that describe the content a 307 or 308
    /// resends: `Content-Type`, `Content-Encoding`, `Content-Language`, `Content-Location`,
    /// `Content-Length`, `Digest` and `Last-Modified`. The session then adds the fields it adds to
    /// any request without them, such as `Accept-Encoding`, its own `User-Agent` when the request
    /// has none, and on Apple platforms the cookies its
    /// `httpCookieStorage` holds for the new URL, unless its configuration sets
    /// `httpShouldSetCookies` to `false` or the request is a TRACE. A removed field stays removed through later redirects,
    /// even one back to the first origin.
    ///
    /// A redirect within the origin keeps what the session keeps. On Apple platforms that is every
    /// field but `Authorization` and `Proxy-Authorization`, which URLSession removes from every
    /// redirect. On Linux it is every field. A `Cookie` the request set itself is sent rather than
    /// the cookies the session's cookie storage holds, until a redirect leaves the origin. On
    /// Linux the first request is the exception: when the storage holds cookies for its URL,
    /// swift-corelibs-foundation sends those instead of the request's own, unless the session's
    /// configuration sets `httpShouldSetCookies` to `false`.
    ///
    /// RFC 9110 §15.4 says that when a redirect changes the method to GET or HEAD, the client
    /// removes "content-specific header fields". So a redirect that makes a GET (a 303, or a 301
    /// or 302 answering a POST) sends no body and none of the content fields above. A 307 or 308
    /// keeps the method, the body and those fields. On Linux, swift-corelibs-foundation resends a
    /// 307 or 308 with the fields but an empty body, because it drops the body from every
    /// redirect it follows, whatever request the delegate returns. So the body reaches a 307's or
    /// 308's new URL only on Apple platforms.
    ///
    /// On every platform, the session's own delegate still decides whether a redirect is
    /// followed, and receives the request with the fields removed. A redirect it refuses is the
    /// answer.
    ///
    /// Tests resolve the real maker with `useProduction()` and pass it a session whose
    /// `URLProtocol` stubs the network, or register a maker that gives a
    /// `MockRESTServiceTransport` for every session with `register { { _ in mock } }`. Either goes
    /// before the configuration is made. A mock that answers streamed requests stubs
    /// ``/RESTService/RESTServiceTransport/stream(_:body:)`` as well as `send`.
    public static let RESTServiceURLSessionTransport = Factory {
        { session in
            _URLSessionTransport(session: session)
        } as @Sendable (URLSession) -> any RESTServiceTransport
    }
}
