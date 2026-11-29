import Foundation

extension HTTPError {
    /// The problem details object (RFC 9457) the error's response carries, its references
    /// resolved against `context`.
    ///
    /// ```swift
    /// do {
    ///     return try await client.get(url).execute()
    /// } catch let error as any HTTPError {
    ///     guard let problem = try error.problemDetails(context: url) else { throw error }
    ///     throw ServiceFailure(type: problem.type, detail: problem.detail)
    /// }
    /// ```
    ///
    /// - Parameter context: The URL to resolve the problem's `type` and `instance` against: the
    ///   request's target URL, as ``ProblemDetails/init(data:response:context:)`` describes.
    /// - Returns: `nil` when the response doesn't label its body `application/problem+json`, and
    ///   for a constant such as ``HTTPClientError/notFound``, which carries no response.
    /// - Throws: ``MalformedProblemDetails`` when the body is labeled `application/problem+json`
    ///   but is not JSON, or its top-level value is not an object.
    /// - Complexity: O(*n*), where *n* is the length of the body.
    public func problemDetails(context: URL) throws(MalformedProblemDetails) -> ProblemDetails? {
        guard let response, let data else { return nil }
        return try ProblemDetails(data: data, response: response, context: context)
    }
}
