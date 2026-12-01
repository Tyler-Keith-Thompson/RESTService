import Foundation
import HTTPTypes

// A protocol over the two classes, rather than one error type for both, so a `catch` can take
// either class alone (`catch let error as HTTPClientError`), and `any HTTPError` takes both.
/// An error status a server answered with: an ``HTTPClientError`` (4xx) or an
/// ``HTTPServerError`` (5xx).
///
/// Catch `any HTTPError` to handle every error status in one place:
///
/// ```swift
/// do {
///     return try await client.get(url).execute()
/// } catch let error as any HTTPError {
///     print(error.status, error.data ?? Data())
/// }
/// ```
public protocol HTTPError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The error's status, which equality compares.
    var status: HTTPResponse.Status { get }
    /// The request that was answered, as it was sent, after the request modifier ran; `nil` for a
    /// constant such as `HTTPClientError.notFound`, which names a status to match.
    var request: HTTPRequest? { get }
    /// The response that carried the status, with its header fields; `nil` for a constant.
    var response: HTTPResponse? { get }
    /// The response's body, such as a problem description; `nil` for a constant. For a streamed
    /// request it is the body's first 1 MiB.
    var data: Data? { get }
    /// The URL the response came from: the one a redirect ended at, or the request's URL when it
    /// wasn't redirected; `nil` for a constant. RFC 3986 §5.1.3 makes it the base URI to resolve
    /// the response's relative references against.
    var url: URL? { get }
}

extension HTTPError {
    // The status and method alone, as the client's own logs carry: the request's path, query and
    // header fields, and the response's body, may hold user data (an account ID, an email
    // address, a token), and an error is often logged or shown with `"\(error)"`. The code
    // without a reason phrase: a response converted from Foundation has none, and HTTPTypes has
    // no public table of the standard ones.
    /// The error's type, status code and the request's method, such as
    /// `HTTPClientError(429, GET)`; a constant has no method.
    public var description: String {
        let details = ["\(status.code)"] + (request.map { [$0.method.rawValue] } ?? [])
        return "\(Self.self)(\(details.joined(separator: ", ")))"
    }
}
