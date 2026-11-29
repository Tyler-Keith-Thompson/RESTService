import Foundation
import HTTPTypes

/// A canned answer to one request: the method and URL it matches, and the response it returns or
/// the error it fails with.
public struct NetworkStub: Sendable {
    /// The method a request must have to match.
    public var method: HTTPRequest.Method
    /// The URL a request must have to match, compared exactly.
    public var url: URL
    /// The response a matching request receives, or the error it fails with.
    public var answer: Answer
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
        self.init(url, method: method, answer: .response(response), heldBy: gate)
    }

    /// A stub that answers `method` requests for `url` with a plain `URLResponse`, not an
    /// `HTTPURLResponse`, carrying `body`, once `gate` opens: an answer with no status, as a
    /// `file:` URL's would be.
    ///
    /// - Parameters:
    ///   - url: The URL a request must have to match, compared exactly.
    ///   - method: The method a request must have to match; GET by default.
    ///   - body: The body the answer carries.
    ///   - gate: The gate a matching request waits at before it is answered; none by default, so
    ///     the request is answered at once.
    public init(_ url: URL, method: HTTPRequest.Method = .get, respondWithoutHTTP body: Data, heldBy gate: ResponseGate? = nil) {
        self.init(url, method: method, answer: .notHTTP(body), heldBy: gate)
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
        self.init(url, method: method, answer: .failure(error), heldBy: gate)
    }

    private init(_ url: URL, method: HTTPRequest.Method, answer: Answer, heldBy gate: ResponseGate?) {
        self.method = method
        self.url = url
        self.answer = answer
        self.gate = gate
    }
}

extension NetworkStub {
    /// What a stub answers a matching request with.
    public enum Answer: Sendable {
        /// An HTTP response.
        case response(StubbedResponse)
        /// A plain `URLResponse`, which has no status, with this body.
        case notHTTP(Data)
        /// A transport failure with this error's code.
        case failure(URLError)
    }
}
