import Foundation

extension HTTPError {
    /// The problem details object (RFC 9457) the error's response carries, its references
    /// resolved against the error's ``url``.
    ///
    /// ```swift
    /// do {
    ///     return try await client.get(url).execute()
    /// } catch let error as any HTTPError {
    ///     guard let problem = try error.problemDetails() else { throw error }
    ///     throw ServiceFailure(type: problem.type, detail: problem.detail)
    /// }
    /// ```
    ///
    /// The problem's `type` and `instance` resolve against ``url``, the URL the response came
    /// from after any redirects, which RFC 3986 §5.1.3 makes the response's base URI, as
    /// ``ProblemDetails/init(data:response:context:)`` describes.
    ///
    /// - Returns: `nil` when the response doesn't label its body `application/problem+json`, and
    ///   for a constant such as ``HTTPClientError/notFound``, which carries no response.
    /// - Throws: ``MalformedProblemDetails`` when the body is labeled `application/problem+json`
    ///   but is not JSON, or its top-level value is not an object.
    /// - Complexity: O(*n*), where *n* is the length of the body.
    public func problemDetails() throws(MalformedProblemDetails) -> ProblemDetails? {
        guard let response, let data, let url else { return nil }
        return try ProblemDetails(data: data, response: response, context: url)
    }
}
