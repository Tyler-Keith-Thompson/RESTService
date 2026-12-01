import Foundation
import HTTPTypes
import OpenAPIRuntime

// A type rather than a tuple, as RESTServiceResponse is: three members read better named, and
// each gets a doc comment of its own. The body is swift-openapi-runtime's HTTPBody, an async
// sequence of byte chunks that says whether its length is known and whether it can be iterated
// more than once, rather than a sequence type of this package's: it is the body type Apple's
// OpenAPI transports already pass around, so a body read from one is a body sent with another.
/// A response whose body arrives as it is read: its status and header fields, its body as a
/// sequence of byte chunks, and the URL it came from.
///
/// A ``RESTServiceTransport`` returns one from ``RESTServiceTransport/stream(_:body:)`` as soon as
/// the response's status and header fields arrive, before its body has. A
/// ``RESTService/RESTService`` hands one to the closure given to
/// ``RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)``.
///
/// ``url`` is the URL of the last request the transport sent, as ``RESTServiceResponse/url`` is.
///
/// Make one to return from a mock of a transport, with a body of any chunks:
///
/// ```swift
/// let streamed = RESTServiceStreamedResponse(
///     response: HTTPResponse(status: .ok),
///     body: HTTPBody(AsyncStream { $0.yield(ArraySlice("first".utf8)); $0.finish() }, length: .unknown),
///     url: url
/// )
/// ```
public struct RESTServiceStreamedResponse: Sendable {
    /// The response's status and header fields.
    public let response: HTTPResponse
    /// The response's body, as chunks of bytes in the order they arrive.
    ///
    /// Its `length` is known when the response announced it and the transport delivers the
    /// bytes as they were sent. A transport's body can be iterated once.
    public let body: HTTPBody
    /// The URL the response came from: the one a redirect ended at, or the request's URL when it
    /// wasn't redirected, which RFC 3986 §5.1.3 makes the base URI of the response's relative
    /// references.
    public let url: URL

    /// The response `response` with body `body`, from `url`.
    ///
    /// - Parameters:
    ///   - response: The response's status and header fields.
    ///   - body: The response's body.
    ///   - url: The URL the response came from, after any redirects.
    public init(response: HTTPResponse, body: HTTPBody, url: URL) {
        self.response = response
        self.body = body
        self.url = url
    }
}
