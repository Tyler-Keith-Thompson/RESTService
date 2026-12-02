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

    /// A stub that answers `method` requests for `url` with a `status` response carrying
    /// `headerFields` exactly as written, and `body`, once `gate` opens.
    ///
    /// The fields go to `HTTPURLResponse` as they are, not through `HTTPFields`, which would
    /// replace a CR, LF or NUL in a value with SP, so a stub can answer with a value no
    /// `StubbedResponse` can hold, as a server that breaks RFC 9110 §5.5 would. What the response
    /// keeps is up to `HTTPURLResponse`: Apple's leaves out a field whose value holds a CR or LF
    /// other than in obs-fold (CR LF then SP or HTAB); swift-corelibs-foundation's keeps every
    /// value.
    ///
    /// - Parameters:
    ///   - url: The URL a request must have to match, compared exactly.
    ///   - method: The method a request must have to match; GET by default.
    ///   - headerFields: The response's header fields, each value as written.
    ///   - status: The response's status; 200 OK by default.
    ///   - body: The response's body; empty by default.
    ///   - gate: The gate a matching request waits at before it is answered; none by default, so
    ///     the request is answered at once.
    public init(
        _ url: URL,
        method: HTTPRequest.Method = .get,
        respondWithRawHeaderFields headerFields: [String: String],
        status: HTTPResponse.Status = .ok,
        body: Data = Data(),
        heldBy gate: ResponseGate? = nil
    ) {
        self.init(url, method: method, answer: .rawHeaderFields(status, headerFields, body), heldBy: gate)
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

    /// A stub that answers `method` requests for `url` with a redirect, a `status` response whose
    /// `Location` is `location`, once `gate` opens, and has the session follow it.
    ///
    /// The redirected request carries every header field of the one redirected, as
    /// swift-corelibs-foundation builds it, so whatever a task delegate removes is all that is
    /// removed. Its method and body change as URLSession changes them: a 303, or a 301 or 302
    /// answering a POST, makes a GET without a body; any other status keeps both. A stub for the
    /// redirected request answers it, and a session delegate that refuses the redirect gets the
    /// redirect as the answer. So does a task delegate that asks the session's delegate, as the
    /// client's does; on Apple platforms, a task delegate that refuses without asking it gets no
    /// answer. A chain that would follow its 21st redirect fails with
    /// `URLError(.httpTooManyRedirects)` after 21 requests, as URLSession's own redirect limit
    /// ends one on Apple platforms and Linux alike.
    ///
    /// - Parameters:
    ///   - url: The URL a request must have to match, compared exactly.
    ///   - method: The method a request must have to match; GET by default.
    ///   - status: The redirect's status; 307 Temporary Redirect by default.
    ///   - location: The URL the request is redirected to, absolute or relative to `url`; the
    ///     `Location` field carries it as written.
    ///   - gate: The gate a matching request waits at before it is redirected; none by default,
    ///     so the request is redirected at once.
    public init(
        _ url: URL,
        method: HTTPRequest.Method = .get,
        redirect status: HTTPResponse.Status = .temporaryRedirect,
        to location: URL,
        heldBy gate: ResponseGate? = nil
    ) {
        self.init(url, method: method, answer: .redirect(status, location), heldBy: gate)
    }

    /// A stub that answers `method` requests for `url` with `response`'s status and header
    /// fields, once `gate` opens, then delivers its body a piece at a time, each piece once its
    /// own gate opens, and finishes, or fails with `error`.
    ///
    /// Each piece reaches the session on its own, so a caller reading the body as it arrives gets
    /// a piece before a later one's gate opens. When the session stops loading the request (its
    /// task was cancelled), the piece waiting at a gate is never delivered, and that gate's
    /// ``ResponseGate/requestStopped()`` returns.
    ///
    /// - Parameters:
    ///   - url: The URL a request must have to match, compared exactly.
    ///   - method: The method a request must have to match; GET by default.
    ///   - response: The response's status and header fields; its body is left out.
    ///   - chunks: The pieces of the body, in order.
    ///   - error: The error the request fails with after the last piece, as a connection that
    ///     drops partway through the body does; `nil` by default, which finishes the body.
    ///   - gate: The gate a matching request waits at before its status and header fields are
    ///     delivered; none by default.
    public init(
        _ url: URL,
        method: HTTPRequest.Method = .get,
        respond response: StubbedResponse,
        inChunks chunks: [StubbedChunk],
        thenFail error: URLError? = nil,
        heldBy gate: ResponseGate? = nil
    ) {
        self.init(url, method: method, answer: .streamed(response, chunks, error), heldBy: gate)
    }

    /// A stub that reads the first `count` bytes of a matching request's body, then stops reading
    /// it and never answers, as a server that stalls partway through an upload does.
    ///
    /// The stub neither reads the rest of the body nor closes the stream it reads from. `gate`'s
    /// ``ResponseGate/requestReceived()`` returns once the bytes are read, and its
    /// ``ResponseGate/requestStopped()`` once the session stops loading the request. Opening the
    /// gate changes nothing: the request is never answered.
    ///
    /// The prefix is recorded as the request's body. On Linux, where URLSession hands a protocol
    /// the body as data, the whole body is.
    ///
    /// - Parameters:
    ///   - url: The URL a request must have to match, compared exactly.
    ///   - method: The method a request must have to match; POST by default.
    ///   - count: How many bytes of the body to read before stalling.
    ///   - gate: The gate that records the request.
    public init(_ url: URL, method: HTTPRequest.Method = .post, stallAfterReading count: Int, heldBy gate: ResponseGate) {
        self.init(url, method: method, answer: .stalled(readingFirst: count), heldBy: gate)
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
        /// An HTTP response with this status, these header fields exactly as written, and this
        /// body.
        case rawHeaderFields(HTTPResponse.Status, [String: String], Data)
        /// A transport failure with this error's code.
        case failure(URLError)
        /// A redirect with this status to this URL, which the session follows.
        case redirect(HTTPResponse.Status, URL)
        /// An HTTP response with this status and these header fields, whose body is delivered in
        /// these pieces, then finishes, or fails with this error.
        case streamed(StubbedResponse, [StubbedChunk], URLError?)
        /// No answer, after reading this many bytes of the request's body and no more.
        case stalled(readingFirst: Int)
    }
}
