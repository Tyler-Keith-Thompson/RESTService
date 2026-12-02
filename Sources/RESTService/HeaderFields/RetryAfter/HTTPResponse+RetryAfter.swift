import Foundation
import HTTPTypes

extension HTTPResponse {
    /// Whether the server is limiting the client's rate: a 429 Too Many Requests (RFC 6585 §4).
    ///
    /// A ``RESTService/RESTService`` request answered with one throws
    /// ``HTTPClientError/tooManyRequests`` carrying the response. A 503 Service Unavailable is not
    /// rate limiting: RFC 9110 §15.6.4 makes it a temporary overload, whether or not it has a
    /// `Retry-After` field.
    ///
    /// - Complexity: O(1).
    public var isRateLimited: Bool {
        status == .tooManyRequests
    }

    /// The response's `Retry-After` field, parsed, or `nil` when it has none.
    ///
    /// - Parameter receivedAt: When the response arrived, which an RFC 850 date reads for its
    ///   century.
    /// - Returns: How long the server asks the client to wait, or `nil` without the field.
    /// - Throws: ``MalformedRetryAfter`` when the field is present but is not a `Retry-After`
    ///   value, including when it is on more than one line.
    /// - Complexity: O(*n*) in the number of header fields, plus the length of the field's value.
    public func retryAfter(receivedAt: Date) throws(MalformedRetryAfter) -> RetryAfter? {
        try headerFields.value(RetryAfter.self, context: receivedAt)
    }
}

extension HTTPResponse {
    // RFC 9110 §10.2.3 names no clock to measure an HTTP-date against. The response's `Date` field
    // is the server's clock, the one that wrote the Retry-After date, so measuring from it cancels
    // the skew between the two clocks, as RFC 9111 §4.2.1 does for `Expires`. A `Date` field that
    // is absent (§6.6.1 lets a 5xx omit it) or doesn't parse is not an error here: §6.6.1 has a
    // recipient with a clock use the time the response was received in its place.
    /// The wait the response's `Retry-After` field asks for, or `nil` when it has none.
    ///
    /// Delay-seconds count from `receivedAt`, when the response arrived (RFC 9110 §10.2.3). An
    /// HTTP-date counts from the response's `Date` field (RFC 9110 §6.6.1), the clock of the server
    /// that wrote it, so a client whose clock disagrees with the server's still waits as long as
    /// the server meant; without a `Date` field that parses, it counts from `receivedAt`.
    ///
    /// ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)`` waits this long. Use
    /// it to wait out a 429 or 503 yourself:
    ///
    /// ```swift
    /// if let wait = try response.retryAfterDelay(receivedAt: receivedAt) {
    ///     try await clock.sleep(for: wait)
    /// }
    /// ```
    ///
    /// - Parameter receivedAt: When the response arrived, which an RFC 850 date reads for its
    ///   century.
    /// - Returns: The wait, from zero through 2^31 seconds, or `nil` without the field.
    /// - Throws: ``MalformedRetryAfter`` when the `Retry-After` field is present but is not a
    ///   `Retry-After` value, including when it is on more than one line.
    /// - Complexity: O(*n*) in the number of header fields, plus the length of the two fields'
    ///   values.
    public func retryAfterDelay(receivedAt: Date) throws(MalformedRetryAfter) -> Duration? {
        guard let retryAfter = try retryAfter(receivedAt: receivedAt) else { return nil }
        let serverDate = try? headerFields.value(OriginationDate.self, context: receivedAt)?.date
        return retryAfter.delay(after: serverDate ?? receivedAt)
    }
}
