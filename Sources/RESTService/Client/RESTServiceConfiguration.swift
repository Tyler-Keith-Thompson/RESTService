import Foundation
import HTTPTypes

/// What the requests a client sends share: the URL their relative URLs resolve against, the
/// header fields they start with, and the transport that sends them.
///
/// Pass one to ``DependencyInjection/Container/RESTService`` to build a client that uses it:
///
/// ```swift
/// let configuration = RESTServiceConfiguration(
///     baseURL: URL(string: "https://api.example.com/v1/"),
///     headerFields: [.accept: "application/json"],
///     transport: transport
/// )
/// let client = Container.RESTService(configuration)
/// ```
///
/// A GET to `URL(string: "users")` from that client goes to `https://api.example.com/v1/users`
/// with an `Accept: application/json` field, through `transport`.
///
/// [RESTServiceURLSession](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceurlsession)
/// adds an initializer that takes a `URLSession` in place of the transport, and
/// [RESTServiceAsyncHTTPClient](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceasynchttpclient)
/// one that takes an AsyncHTTPClient `HTTPClient`.
public struct RESTServiceConfiguration: Sendable {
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
    /// A transport that follows redirects decides which fields a redirect keeps.
    public var headerFields: HTTPFields
    /// The `User-Agent` every request starts with, ``UserAgent/restService`` by default, or `nil`
    /// for none.
    ///
    /// RFC 9110 §10.1.5 says "A user agent SHOULD send a User-Agent header field in each request
    /// unless specifically configured not to do so." So every request starts with this value,
    /// whatever its origin and method, a TRACE included: it names software, not the user, so it
    /// carries none of the sensitive data RFC 9110 §9.3.8 keeps out of a TRACE. A request that
    /// starts with a `User-Agent` from ``headerFields`` keeps that one instead.
    ///
    /// The request modifier receives it in the `HTTPRequest`, so a `User-Agent` it sets replaces
    /// this one, and one it removes isn't sent.
    ///
    /// With `nil`, the client adds no `User-Agent`, so a request carries one only if
    /// ``headerFields`` or the request modifier sets it, or the transport adds its own. A
    /// `URLSession` adds its own to a request without one, and an app can't stop it, so over
    /// URLSession `nil` sends the session's `User-Agent`: the one in its configuration's
    /// `httpAdditionalHeaders`, or else the system's. A `User-Agent` on the request, this one
    /// included, replaces the session's.
    public var userAgent: UserAgent?
    /// The transport that sends requests and returns their answers.
    public var transport: any RESTServiceTransport

    /// A configuration with `baseURL`, `headerFields`, `userAgent` and `transport`.
    ///
    /// - Parameters:
    ///   - baseURL: The URL relative URLs resolve against; none by default, so a URL without a
    ///     scheme can't be sent.
    ///   - headerFields: The header fields a request to the base URL's origin starts with, or
    ///     every request when there is no base URL; none by default.
    ///   - userAgent: The `User-Agent` every request starts with, unless `headerFields` sets
    ///     one; ``UserAgent/restService`` by default, or `nil` for none.
    ///   - transport: The transport that sends requests.
    public init(
        baseURL: URL? = nil,
        headerFields: HTTPFields = [:],
        userAgent: UserAgent? = .restService,
        transport: any RESTServiceTransport
    ) {
        self.baseURL = baseURL
        self.headerFields = headerFields
        self.userAgent = userAgent
        self.transport = transport
    }
}
