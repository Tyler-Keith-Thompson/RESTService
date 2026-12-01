import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import HTTPTypesFoundation

// The leading underscore keeps the conformer out of autocomplete, so callers reach for the
// protocol and resolve it from `Container.RESTServiceURLSessionTransport`.
//
// Equal when they send over the same session object, so two configurations built over one
// session compare equal.
/// The transport that sends requests over a `URLSession`.
struct _URLSessionTransport: RESTServiceTransport, Hashable {
    /// The session requests go over.
    let session: URLSession

    /// A transport sending requests over `session`.
    init(session: URLSession) {
        self.session = session
    }

    // Sent in a data task of its own rather than through HTTPTypesFoundation's
    // `URLSession.data(for:)` and `upload(for:from:)`, which return the same pair: theirs throw a
    // private conversion error, where callers need `invalidRequest` and `notHTTPResponse`, and a
    // body would go as an upload task. The task's delegate, not the session's, takes the fields
    // the client generated off a redirect to another origin, so the caller's session and its
    // delegate stay theirs.
    func send(_ request: HTTPRequest, body: Data?) async throws -> RESTServiceResponse {
        let urlRequest = try URLRequest(sending: request, body: body)
        // HTTPTypesFoundation's bridge makes a URLRequest only from a request with a URL, so this
        // never throws; it is checked rather than unwrapped so a bridge that changes can't trap.
        guard let sentURL = urlRequest.url else { throw RESTServiceError.invalidRequest }
        let answer: (data: Data, response: URLResponse)
        do {
            answer = try await session.deferredDataTask(for: urlRequest, delegate: RedirectDelegate(sending: request)).execute()
        } catch let error as URLError {
            throw error.failure
        }
        // Only an HTTP response has a status; any other URLResponse (a file: URL's, say) is no
        // answer to an HTTP request.
        guard let httpURLResponse = answer.response as? HTTPURLResponse, let response = httpURLResponse.httpResponse else {
            throw RESTServiceError.notHTTPResponse
        }
        // The response's URL is the last one a redirect reached. Every public HTTPURLResponse
        // initializer takes a URL, so it is never nil here; it is optional only in Foundation's
        // signature. The URL the request was sent to stands in for it rather than a force unwrap,
        // so a Foundation that one day gives nil can't trap.
        return RESTServiceResponse(data: answer.data, response: response, url: httpURLResponse.url ?? sentURL)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.session === rhs.session
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(session))
    }
}

// The session is the factory's parameter, so each service sends over a session of its own. The
// scope is unique: a transport holds nothing but its session, and a `.cached` or `.shared` scope
// would keep every session it was ever handed for the life of the factory.
extension Container {
    /// The transport that sends a client's requests over a `URLSession`, the one a
    /// ``RESTServiceConfiguration`` uses by default over `URLSession.shared`.
    ///
    /// ```swift
    /// let transport = Container.RESTServiceURLSessionTransport(URLSession(configuration: .ephemeral))
    /// let client = Container.RESTService(RESTServiceConfiguration(transport: transport))
    /// ```
    ///
    /// The session's configuration decides what a `URLSession` decides, such as timeouts and
    /// caching (its `urlCache` and `requestCachePolicy`). Each request is built with the default
    /// cache policy and timeout, so the configuration's apply. Two transports over the same session
    /// are equal.
    ///
    /// **What it can't send.** It throws ``RESTServiceError/invalidRequest`` and sends nothing for
    /// a request with no scheme, an empty authority (`https:///users`) or no path, an OPTIONS
    /// request for `*`, and a CONNECT, whose request-target is a host and port alone
    /// (RFC 9110 §9.3.6), which a `URLSession` can't send. A `nil` body and an empty one are sent
    /// alike. URLSession refuses a GET with a non-empty body, which fails as
    /// ``TransportFailure/other``.
    ///
    /// **Failures.** A `URLError` becomes a ``TransportFailure``. ``TransportFailure/notSent`` is
    /// a code Apple documents as no connection made: `cannotFindHost`, `dnsLookupFailed`,
    /// `cannotConnectToHost`, `notConnectedToInternet`, `dataNotAllowed`,
    /// `internationalRoamingOff` and `callIsActive`. ``TransportFailure/timedOut`` is `timedOut`,
    /// ``TransportFailure/connectionLost`` is `networkConnectionLost`, and every other code is
    /// ``TransportFailure/other``. `cancelled` is `CancellationError` when the task sending the
    /// request was cancelled, and ``TransportFailure/other`` when it wasn't (the session was
    /// invalidated). An answer that isn't an `HTTPURLResponse` throws
    /// ``RESTServiceError/notHTTPResponse``.
    ///
    /// **Redirects.** The session follows redirects itself, and the response's URL is the last
    /// one reached. RFC 9110 §15.4 says a client following one SHOULD remove "Resource-specific
    /// header fields, including (but not limited to) Referer, Origin, Authorization, and Cookie",
    /// and should consider removing the fields the caller added "where there are security
    /// implications". So a redirect to an origin other than that of the URL that answered with it
    /// loses every field the request was sent with (the defaults and the request modifier's
    /// alike) and any `Authorization`, `Proxy-Authorization` or `Cookie`, whatever set it. The
    /// fields that describe the content a 307 or 308 resends stay: `Content-Type`,
    /// `Content-Encoding`, `Content-Language`, `Content-Location`, `Content-Length`, `Digest` and
    /// `Last-Modified`. The session then adds the fields it adds to any request, such as
    /// `User-Agent` and `Accept-Encoding`, and on Apple platforms the cookies its
    /// `httpCookieStorage` holds for the new URL, unless its configuration sets
    /// `httpShouldSetCookies` to `false`. A removed field stays removed through later redirects,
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
    /// Tests resolve the real transport with `useProduction()` over a session whose
    /// `URLProtocol` stubs the network, or register a `MockRESTServiceTransport` for every
    /// session with `register { _ in mock }`.
    public static let RESTServiceURLSessionTransport = Factory { (session: URLSession) in
        _URLSessionTransport(session: session) as RESTServiceTransport
    }
}

extension URLRequest {
    // A request modifier may remove the scheme, authority or path, which leaves no URL to send to,
    // or supply the authority a URL like `https:///users` lacked. HTTPTypes gives an OPTIONS
    // request for `*` no URL either, and URLSession has no way to send one.
    fileprivate init(sending request: HTTPRequest, body: Data?) throws(RESTServiceError) {
        // RFC 9110 §9.3.6 gives CONNECT a request-target "consisting of only the host and port
        // number of the tunnel destination", and RFC 9112 §3.2.3 says a client "MUST send only the
        // host and port". URLSession sends every method to a URL's path, and a data task can't
        // carry a tunnel, nor an extended CONNECT's stream (HTTPTypesFoundation would rewrite a
        // "websocket" one into a GET to a ws: URL). So every CONNECT throws. The client refuses
        // one before it reaches a transport; this transport refuses one too, as anyone may call
        // it directly.
        guard request.method != .connect else { throw .invalidRequest }
        // An empty authority (`https:///users`) names no host. Apple's URLRequest bridge refuses
        // it, but on Linux it builds a URL that a session would try to send.
        guard request.authority?.isEmpty != true else { throw .invalidRequest }
        guard var urlRequest = URLRequest(httpRequest: request) else {
            throw .invalidRequest
        }
        urlRequest.httpBody = body
        self = urlRequest
    }
}

extension URLError {
    // URLSession reports the cancellation of its task as URLError(.cancelled), so when the task
    // sending the request is cancelled, the caller gets the CancellationError cancellation means
    // everywhere else, which Afluent's `retry` never retries. A URLError(.cancelled) the task
    // didn't ask for (the session was invalidated) is a failure like any other.
    //
    // Only the codes Apple documents as no connection made count as never sent: a failed TLS
    // handshake (`secureConnectionFailed`) is left out, as Apple doesn't say whether the request
    // was written, and so is a code that fails the same way every time (`badURL`,
    // `appTransportSecurityRequiresSecureConnection`).
    fileprivate var failure: any Error {
        switch code {
        case .cancelled where Task.isCancelled: CancellationError()
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .notConnectedToInternet,
             .dataNotAllowed, .internationalRoamingOff, .callIsActive: TransportFailure.notSent
        case .timedOut: TransportFailure.timedOut
        case .networkConnectionLost: TransportFailure.connectionLost
        default: TransportFailure.other
        }
    }
}
