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

    /// A stub that answers `method` requests for `url` with `response`.
    ///
    /// - Parameters:
    ///   - url: The URL a request must have to match, compared exactly.
    ///   - method: The method a request must have to match; GET by default.
    ///   - response: The response a matching request receives.
    public init(_ url: URL, method: HTTPRequest.Method = .get, respond response: StubbedResponse) {
        self.method = method
        self.url = url
        self.response = response
    }
}
