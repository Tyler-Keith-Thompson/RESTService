import Foundation
import HTTPTypes

/// A canned answer to one request: the method and URL it matches, and the response it returns or
/// the error it fails with.
public struct NetworkStub: Sendable {
    /// The method a request must have to match.
    public var method: HTTPRequest.Method
    /// The URL a request must have to match, compared exactly.
    public var url: URL
    // A Result rather than an enum of this module's: a stub either answers or fails, which is
    // what Result already says.
    /// The response a matching request receives, or the error it fails with.
    public var result: Result<StubbedResponse, URLError>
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
        self.init(url, method: method, result: .success(response), heldBy: gate)
    }

    /// A stub that fails `method` requests for `url` with `error`, once `gate` opens, as a
    /// transport failure would.
    ///
    /// The session's caller sees a `URLError` with the code of `error`.
    ///
    /// - Parameters:
    ///   - url: The URL a request must have to match, compared exactly.
    ///   - method: The method a request must have to match; GET by default.
    ///   - error: The error a matching request fails with.
    ///   - gate: The gate a matching request waits at before it fails; none by default, so the
    ///     request fails at once.
    public init(_ url: URL, method: HTTPRequest.Method = .get, fail error: URLError, heldBy gate: ResponseGate? = nil) {
        self.init(url, method: method, result: .failure(error), heldBy: gate)
    }

    private init(_ url: URL, method: HTTPRequest.Method, result: Result<StubbedResponse, URLError>, heldBy gate: ResponseGate?) {
        self.method = method
        self.url = url
        self.result = result
        self.gate = gate
    }
}
