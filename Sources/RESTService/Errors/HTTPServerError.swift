import Foundation
import HTTPTypes

// The payload departs from the payload-free rule on purpose: a 5xx's header fields
// (`Retry-After` on a 503), its body and the request it answers (whose method says whether it may
// be repeated) are what the caller acts on, and a payload-free error would lose them. Equality
// compares the status alone, so the constants below match a thrown error whatever it carries.
/// A response whose status is a server error, 500 through 599 (RFC 9110 §15.6): the server
/// failed to fulfill a request that may be valid.
///
/// A ``RESTService/RESTService`` request throws one for every 5xx, carrying the request sent, the
/// response, its body and the URL it came from, a code HTTPTypes doesn't name included. It throws
/// one for a status outside 100 through 599 too, which RFC 9110 §15 says a client should handle as
/// a 5xx: that error's ``HTTPServerError/status`` is 500
/// (``HTTPServerError/internalServerError``), and its ``HTTPServerError/response`` carries the
/// status the server sent. Match a status with its constant:
///
/// ```swift
/// do {
///     return try await client.get(url).execute()
/// } catch HTTPServerError.serviceUnavailable {
///     return nil
/// }
/// ```
public struct HTTPServerError: HTTPError {
    /// The error's status, 500 through 599: the response's, or 500 for a response whose status is
    /// outside 100 through 599.
    public let status: HTTPResponse.Status
    /// The request that was answered, as it was sent; `nil` for a constant.
    public let request: HTTPRequest?
    /// The response that carried the status; `nil` for a constant.
    ///
    /// Its status is ``status``, except for a response whose status is outside 100 through 599,
    /// which keeps that status while ``status`` is 500 (RFC 9110 §15).
    public let response: HTTPResponse?
    /// The response's body; `nil` for a constant.
    public let data: Data?
    /// The URL the response came from, after any redirects; `nil` for a constant.
    ///
    /// RFC 3986 §5.1.3 makes it the response's base URI, the context for its relative references,
    /// such as a problem's ``ProblemDetails/type``, which ``HTTPError/problemDetails()`` resolves
    /// against it.
    public let url: URL?

    /// The error for `response` to `request`, with its body and the URL it came from, as a
    /// request answered with a 5xx throws it.
    ///
    /// A ``RESTService/RESTService`` request makes these itself. Make one to throw from a mock of
    /// it, so the caller sees what a real answer carries:
    ///
    /// ```swift
    /// let error = try HTTPServerError(
    ///     request: HTTPRequest(method: .get, url: url),
    ///     response: HTTPResponse(status: .serviceUnavailable),
    ///     data: Data(),
    ///     url: url
    /// )
    /// ```
    ///
    /// - Parameters:
    ///   - request: The request that was answered, as it was sent.
    ///   - response: The response, whose status is 500 through 599.
    ///   - data: The response's body.
    ///   - url: The URL the response came from: the one a redirect ended at, or the request's
    ///     URL when it wasn't redirected (RFC 3986 §5.1.3).
    /// - Throws: ``NotServerErrorStatus`` when `response`'s status is not 500 through 599.
    public init(request: HTTPRequest, response: HTTPResponse, data: Data, url: URL) throws(NotServerErrorStatus) {
        guard response.status.kind == .serverError else { throw NotServerErrorStatus() }
        status = response.status
        self.request = request
        self.response = response
        self.data = data
        self.url = url
    }

    // RFC 9110 §15: "A client that receives a response with an invalid status code SHOULD process
    // the response as if it had a 5xx (Server Error) status code", and a client treats a code of a
    // class it doesn't recognize as the class's x00, so the status is 500. The response keeps the
    // code the server sent. Package rather than public: the public initializer refuses a status
    // that isn't 5xx, so a mock can't make an error no real answer gives; the URLSession module's
    // background session needs it to classify as the client does.
    /// The error for `response` to `request`, whose status is outside 100 through 599, as a 500.
    ///
    /// - Parameters:
    ///   - request: The request that was answered, as it was sent.
    ///   - response: The response, whose status is outside 100 through 599.
    ///   - data: The response's body.
    ///   - url: The URL the response came from.
    package init(request: HTTPRequest, invalidStatusResponse response: HTTPResponse, data: Data, url: URL) {
        status = .internalServerError
        self.request = request
        self.response = response
        self.data = data
        self.url = url
    }

    /// The constant for `status`, carrying nothing.
    private init(status: HTTPResponse.Status) {
        self.status = status
        request = nil
        response = nil
        data = nil
        url = nil
    }

    /// Whether the two have the same status, whatever they carry.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.status == rhs.status
    }

    /// Hashes the status alone, as equality compares it.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(status)
    }

    /// Whether `error` is an ``HTTPServerError`` with `pattern`'s status, so a `catch` or `case`
    /// can name a constant: `catch HTTPServerError.serviceUnavailable`.
    public static func ~= (pattern: Self, error: any Error) -> Bool {
        (error as? Self) == pattern
    }
}

extension HTTPServerError {
    /// 500 Internal Server Error.
    public static let internalServerError = Self(status: .internalServerError)
    /// 501 Not Implemented.
    public static let notImplemented = Self(status: .notImplemented)
    /// 502 Bad Gateway.
    public static let badGateway = Self(status: .badGateway)
    /// 503 Service Unavailable: the server is overloaded or down for maintenance, for now
    /// (RFC 9110 §15.6.4).
    ///
    /// ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
    /// waits it out and sends the request again.
    public static let serviceUnavailable = Self(status: .serviceUnavailable)
    /// 504 Gateway Timeout.
    public static let gatewayTimeout = Self(status: .gatewayTimeout)
    /// 505 HTTP Version Not Supported.
    public static let httpVersionNotSupported = Self(status: .httpVersionNotSupported)
    /// 511 Network Authentication Required.
    public static let networkAuthenticationRequired = Self(status: .networkAuthenticationRequired)
}
