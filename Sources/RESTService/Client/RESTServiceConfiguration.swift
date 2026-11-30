import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes

/// What the requests a client sends share: the URL their relative URLs resolve against, the
/// header fields they start with, and the session they go over.
///
/// Pass one to ``DependencyInjection/Container/RESTService`` to build a client that uses it:
///
/// ```swift
/// let configuration = RESTServiceConfiguration(
///     baseURL: URL(string: "https://api.example.com/v1/"),
///     headerFields: [.accept: "application/json"],
///     session: URLSession(configuration: .ephemeral)
/// )
/// let client = Container.RESTService(configuration)
/// ```
///
/// A GET to `URL(string: "users")` from that client goes to `https://api.example.com/v1/users`
/// with an `Accept: application/json` field, over the ephemeral session.
///
/// Configurations are equal when their base URLs and header fields are equal and they use the
/// same session object.
public struct RESTServiceConfiguration: Sendable, Hashable {
    /// The URL a request's URL resolves against when it has no scheme; `nil` for none.
    ///
    /// A URL without a scheme is a relative reference, resolved as RFC 3986 §5.2 describes, so the
    /// base's last path segment is replaced unless the base ends in a slash: with
    /// `https://api.example.com/v1`, `users` resolves to `https://api.example.com/users`, while
    /// with `https://api.example.com/v1/` it resolves to `https://api.example.com/v1/users`. A
    /// reference that starts with a slash replaces the base's whole path. A reference with a path
    /// takes its own query, or none, so the base's query is dropped. A reference with no path keeps
    /// the base's path, and keeps the base's query too unless it has a query of its own: `?q=1`
    /// replaces the base's query, while a fragment-only reference such as `#section` targets the
    /// base URL with its query. A fragment is never sent, as RFC 9110 §7.1 has the target URI
    /// exclude it. A URL with a scheme is sent as it is, whatever the base. `host:port/path`
    /// without a scheme reads `host` as the scheme, so write `//host:port/path` or a full URL to
    /// name another host.
    public var baseURL: URL?
    /// The header fields a request starts with.
    ///
    /// With a ``baseURL``, they go only to requests for the base's origin: the same scheme, host
    /// and port, where a missing port is the scheme's default (80 for http, 443 for https). A
    /// request for another origin, through an absolute URL or a `//host` reference, starts with
    /// none, so a default `Authorization` never reaches another server. With no base URL, every
    /// request starts with them. A TRACE never does: its response echoes the request, and
    /// RFC 9110 §9.3.8 says a client MUST NOT generate fields with sensitive data, such as stored
    /// credentials, in one. A request modifier that turns another method into TRACE has the
    /// defaults it still returns removed.
    ///
    /// The request modifier receives them in the `HTTPRequest`, so a field it sets with the same
    /// name replaces the default, and one it removes isn't sent.
    ///
    /// The session follows redirects itself. RFC 9110 §15.4 says a client following one SHOULD
    /// remove "Resource-specific header fields, including (but not limited to) Referer, Origin,
    /// Authorization, and Cookie", and should consider removing the fields the caller added "where
    /// there are security implications". So a redirect to an origin other than that of the URL
    /// that answered with it loses every field the request was sent with (the defaults and the
    /// request modifier's alike) and any `Authorization`, `Proxy-Authorization` or `Cookie`,
    /// whatever set it. The fields that describe the content a 307 or 308 resends stay:
    /// `Content-Type`, `Content-Encoding`, `Content-Language`, `Content-Location`,
    /// `Content-Length`, `Digest` and `Last-Modified`. The session then adds the fields it adds to
    /// any request, such as `User-Agent` and `Accept-Encoding`, and on Apple platforms the cookies
    /// its `httpCookieStorage` holds for the new URL, unless its configuration sets
    /// `httpShouldSetCookies` to `false`. A removed field stays removed through later redirects,
    /// even one back to the base's origin.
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
    /// or 302 answering a POST) sends no body, and none of `Content-Type`, `Content-Encoding`,
    /// `Content-Language`, `Content-Location`, `Content-Length`, `Digest` or `Last-Modified`. A 307
    /// or 308 keeps the method, the body and those fields. On Linux, swift-corelibs-foundation
    /// resends a 307 or 308 with the fields but an empty body, because it drops the body from
    /// every redirect it follows, whatever request the delegate returns. So the body reaches a
    /// 307's or 308's new URL only on Apple platforms.
    ///
    /// On every platform, the session's own delegate still decides whether a redirect is
    /// followed, and receives the request with the fields removed.
    public var headerFields: HTTPFields
    /// The session requests are sent over.
    public var session: URLSession

    /// A configuration with `baseURL`, `headerFields` and `session`.
    ///
    /// - Parameters:
    ///   - baseURL: The URL relative URLs resolve against; none by default, so a URL without a
    ///     scheme can't be sent.
    ///   - headerFields: The header fields a request to the base URL's origin starts with, or
    ///     every request when there is no base URL; none by default.
    ///   - session: The session requests are sent over; `URLSession.shared` by default.
    public init(baseURL: URL? = nil, headerFields: HTTPFields = [:], session: URLSession = .shared) {
        self.baseURL = baseURL
        self.headerFields = headerFields
        self.session = session
    }
}
