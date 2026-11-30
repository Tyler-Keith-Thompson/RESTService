import Foundation
import HTTPTypes

// The payload departs from the payload-free rule on purpose: a 4xx's header fields
// (`Retry-After`, `WWW-Authenticate`), its body (a problem description) and the request it
// answers (whose method says whether it may be repeated) are what the caller acts on, and a
// payload-free error would lose them. Equality compares the status alone, so the constants below
// match a thrown error whatever it carries.
/// A response whose status is a client error, 400 through 499 (RFC 9110 §15.5): the request
/// can't be fulfilled as sent.
///
/// A ``RESTService/RESTService`` request throws one for every 4xx, carrying the request sent, the
/// response, its body and the URL it came from, a code HTTPTypes doesn't name included. Match a
/// status with its constant:
///
/// ```swift
/// do {
///     return try await client.get(url).execute()
/// } catch HTTPClientError.notFound {
///     return nil
/// }
/// ```
public struct HTTPClientError: HTTPError {
    /// The error's status, 400 through 499.
    public let status: HTTPResponse.Status
    /// The request that was answered, as it was sent; `nil` for a constant.
    public let request: HTTPRequest?
    /// The response that carried the status; `nil` for a constant.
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
    /// request answered with a 4xx throws it.
    ///
    /// A ``RESTService/RESTService`` request makes these itself. Make one to throw from a mock of
    /// it, so the caller sees what a real answer carries:
    ///
    /// ```swift
    /// let error = try HTTPClientError(
    ///     request: HTTPRequest(method: .get, url: url),
    ///     response: HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"]),
    ///     data: Data(),
    ///     url: url
    /// )
    /// ```
    ///
    /// - Parameters:
    ///   - request: The request that was answered, as it was sent.
    ///   - response: The response, whose status is 400 through 499.
    ///   - data: The response's body.
    ///   - url: The URL the response came from: the one a redirect ended at, or the request's
    ///     URL when it wasn't redirected (RFC 3986 §5.1.3).
    /// - Throws: ``NotClientErrorStatus`` when `response`'s status is not 400 through 499.
    public init(request: HTTPRequest, response: HTTPResponse, data: Data, url: URL) throws(NotClientErrorStatus) {
        guard response.status.kind == .clientError else { throw NotClientErrorStatus() }
        status = response.status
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

    /// Whether `error` is an ``HTTPClientError`` with `pattern`'s status, so a `catch` or `case`
    /// can name a constant: `catch HTTPClientError.tooManyRequests`.
    public static func ~= (pattern: Self, error: any Error) -> Bool {
        (error as? Self) == pattern
    }
}

extension HTTPClientError {
    /// 400 Bad Request.
    public static let badRequest = Self(status: .badRequest)
    /// 401 Unauthorized.
    public static let unauthorized = Self(status: .unauthorized)
    /// 403 Forbidden.
    public static let forbidden = Self(status: .forbidden)
    /// 404 Not Found.
    public static let notFound = Self(status: .notFound)
    /// 405 Method Not Allowed.
    public static let methodNotAllowed = Self(status: .methodNotAllowed)
    /// 406 Not Acceptable.
    public static let notAcceptable = Self(status: .notAcceptable)
    /// 407 Proxy Authentication Required.
    public static let proxyAuthenticationRequired = Self(status: .proxyAuthenticationRequired)
    /// 408 Request Timeout.
    public static let requestTimeout = Self(status: .requestTimeout)
    /// 409 Conflict.
    public static let conflict = Self(status: .conflict)
    /// 410 Gone.
    public static let gone = Self(status: .gone)
    /// 411 Length Required.
    public static let lengthRequired = Self(status: .lengthRequired)
    /// 412 Precondition Failed.
    public static let preconditionFailed = Self(status: .preconditionFailed)
    /// 413 Content Too Large.
    public static let contentTooLarge = Self(status: .contentTooLarge)
    /// 414 URI Too Long.
    public static let uriTooLong = Self(status: .uriTooLong)
    /// 415 Unsupported Media Type.
    public static let unsupportedMediaType = Self(status: .unsupportedMediaType)
    /// 416 Range Not Satisfiable.
    public static let rangeNotSatisfiable = Self(status: .rangeNotSatisfiable)
    /// 417 Expectation Failed.
    public static let expectationFailed = Self(status: .expectationFailed)
    /// 421 Misdirected Request.
    public static let misdirectedRequest = Self(status: .misdirectedRequest)
    /// 422 Unprocessable Content.
    public static let unprocessableContent = Self(status: .unprocessableContent)
    /// 425 Too Early.
    public static let tooEarly = Self(status: .tooEarly)
    /// 426 Upgrade Required.
    public static let upgradeRequired = Self(status: .upgradeRequired)
    /// 428 Precondition Required.
    public static let preconditionRequired = Self(status: .preconditionRequired)
    /// 429 Too Many Requests: the server is limiting the client's rate (RFC 6585 §4).
    ///
    /// ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
    /// waits out the `Retry-After` its response carries and sends the request again.
    public static let tooManyRequests = Self(status: .tooManyRequests)
    /// 431 Request Header Fields Too Large.
    public static let requestHeaderFieldsTooLarge = Self(status: .requestHeaderFieldsTooLarge)
    /// 451 Unavailable For Legal Reasons.
    public static let unavailableForLegalReasons = Self(status: .unavailableForLegalReasons)
}
