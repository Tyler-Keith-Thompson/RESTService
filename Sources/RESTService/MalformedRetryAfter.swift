/// A Retry-After field value that is neither delay-seconds nor an HTTP-date RFC 9110 allows, or
/// names an instant outside the years 0000 through 9999.
///
/// ``RetryAfter/init(_:receivedAt:)`` throws it.
public struct MalformedRetryAfter: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
