import Foundation
import HTTPTypes

/// What a server answered: the response's status and header fields, and its body.
public struct Response: Sendable, Hashable {
    /// The response's body; empty when the server sent none.
    public var body: Data
    /// The response's status and header fields.
    public var httpResponse: HTTPResponse

    /// A response with `body` and `httpResponse`.
    ///
    /// - Parameters:
    ///   - body: The response's body.
    ///   - httpResponse: The response's status and header fields.
    public init(body: Data, httpResponse: HTTPResponse) {
        self.body = body
        self.httpResponse = httpResponse
    }
}

extension Response {
    /// The response's status; its `kind` is the status class RFC 9110 §15 names after the code's
    /// first digit.
    ///
    /// - Complexity: O(1).
    public var status: HTTPResponse.Status {
        httpResponse.status
    }

    /// Whether the server is asking the client to slow down: a 429 Too Many Requests (RFC 6585
    /// §4), or a 503 Service Unavailable with a `Retry-After` field (RFC 9110 §15.6.4), which marks
    /// the overload as temporary.
    ///
    /// The field only needs to be present; ``retryAfter(receivedAt:)`` parses it.
    ///
    /// - Complexity: O(*n*) in the number of header fields.
    public var isRateLimited: Bool {
        switch status {
        case .tooManyRequests: true
        case .serviceUnavailable: httpResponse.headerFields.contains(RetryAfter.fieldName)
        default: false
        }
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
        try httpResponse.headerFields.value(RetryAfter.self, context: receivedAt)
    }
}
