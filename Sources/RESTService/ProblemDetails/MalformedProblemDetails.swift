/// A body labeled `application/problem+json` that is not a problem details object: not JSON, or
/// JSON whose top-level value is not an object (RFC 9457 §3).
///
/// ``ProblemDetails/init(data:response:context:)`` and ``HTTPErrorModule/HTTPError/problemDetails()``
/// throw it.
public struct MalformedProblemDetails: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
