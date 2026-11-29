import Foundation
import HTTPTypes

/// The status, header fields and body a stubbed request receives.
public struct StubbedResponse: Sendable {
    /// The response's status.
    public var status: HTTPResponse.Status
    /// The response's header fields.
    public var headerFields: HTTPFields
    /// The response's body.
    public var body: Data

    /// A response with `status`, `headerFields` and `body`.
    ///
    /// - Parameters:
    ///   - status: The response's status; 200 OK by default.
    ///   - headerFields: The response's header fields; none by default.
    ///   - body: The response's body; empty by default.
    public init(status: HTTPResponse.Status = .ok, headerFields: HTTPFields = [:], body: Data = Data()) {
        self.status = status
        self.headerFields = headerFields
        self.body = body
    }
}
