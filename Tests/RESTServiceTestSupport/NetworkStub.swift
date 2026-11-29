import Foundation
import HTTPTypes

/// A canned answer to one request: the method and URL it matches and the response it returns.
public struct NetworkStub: Sendable {
    /// The method a request must have to match.
    public var method: HTTPRequest.Method
    /// The URL a request must have to match, compared exactly.
    public var url: URL
    /// The response a matching request receives.
    public var response: StubbedResponse
    /// The gate a matching request waits at before it is answered; `nil` answers at once.
    public var gate: ResponseGate?

    /// A stub that answers `method` requests for `url` with `response`, once `gate` opens.
    ///
    /// - Parameters:
    ///   - url: The URL a request must have to match, compared exactly.
    ///   - method: The method a request must have to match; GET by default.
    ///   - response: The response a matching request receives.
    ///   - gate: The gate a matching request waits at before it is answered; none by default, so
    ///     the request is answered at once.
    public init(_ url: URL, method: HTTPRequest.Method = .get, respond response: StubbedResponse, heldBy gate: ResponseGate? = nil) {
        self.method = method
        self.url = url
        self.response = response
        self.gate = gate
    }
}
