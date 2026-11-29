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
    // Internal, for every operator that waits as a server asks (responding to rate limiting now,
    // polling a 202 Accepted later); an operator treats a field it can't read as absent.
    //
    // RFC 9110 §10.2.3 names no clock to measure an HTTP-date against. The response's `Date`
    // field is the server's clock, the one that wrote the Retry-After date, so measuring from it
    // cancels the skew between the two clocks, as RFC 9111 §4.2.1 does for `Expires`; without a
    // `Date` field that parses (RFC 9110 §6.6.1 lets a 5xx omit it), the client's clock stands in.
    /// The wait the `Retry-After` field asks for, or `nil` when the field is absent or malformed.
    ///
    /// Delay-seconds counts from when the response arrived. An HTTP-date counts from the
    /// response's `Date` field when it parses, and from `receivedAt` otherwise.
    func retryAfterDelay(receivedAt: Date) -> Duration? {
        guard let retryAfter = try? retryAfter(receivedAt: receivedAt) else { return nil }
        return retryAfter.delay(after: serverDate(receivedAt: receivedAt) ?? receivedAt)
    }

    /// The response's `Date` field, when it holds an HTTP-date.
    private func serverDate(receivedAt: Date) -> Date? {
        // `Date` and `Retry-After` share the HTTP-date grammar (RFC 9110 §5.6.7), so its parser
        // reads both; a `Date` field of digits is malformed, not delay-seconds.
        guard let fieldValue = headerFields[.date],
              case .httpDate(let date) = try? RetryAfter(fieldValue, context: receivedAt) else { return nil }
        return date
    }
}
