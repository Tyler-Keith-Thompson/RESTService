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
    /// The response's body, such as a problem description; `nil` for a constant.
    var data: Data? { get }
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
