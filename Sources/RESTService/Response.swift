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
