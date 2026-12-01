import Foundation
import HTTPTypes

// A type rather than a tuple: three members read better named (`.data`, `.response`, `.url`)
// than destructured by position, and each gets a doc comment of its own.
/// What a ``RESTService/RESTService`` request gives for a 1xx, 2xx or 3xx status: the response's
/// body, its status and header fields, and the URL it came from. A ``RESTServiceTransport``
/// returns one for every answer, whatever its status.
///
/// ``url`` is the URL of the last request the transport sent: the one a redirect ended at, or the
/// URL the request was sent to when it wasn't redirected. RFC 3986 §5.1.3 makes it the base URI
/// of the response, so it is the context to resolve the response's relative references against,
/// such as a ``Location``, a ``WebLinks`` target or a problem's ``ProblemDetails/type``:
///
/// ```swift
/// let created = try await client.post(collection, body: payload).execute()
/// let location = try created.response.headerFields.value(Location.self, context: created.url)?.url
/// ```
///
/// Make one to return from a mock of the client or of its transport, as a real request would answer.
public struct RESTServiceResponse: Hashable, Sendable {
    /// The response's body; empty for a HEAD request, whose response has no content
    /// (RFC 9110 §9.3.2).
    public let data: Data
    /// The response's status and header fields.
    public let response: HTTPResponse
    /// The URL the response came from: the one a redirect ended at, or the request's URL when it
    /// wasn't redirected, which RFC 3986 §5.1.3 makes the base URI of the response's relative
    /// references.
    public let url: URL

    /// The response `response` with body `data`, from `url`.
    ///
    /// - Parameters:
    ///   - data: The response's body.
    ///   - response: The response's status and header fields.
    ///   - url: The URL the response came from, after any redirects.
    public init(data: Data, response: HTTPResponse, url: URL) {
        self.data = data
        self.response = response
        self.url = url
    }
}
