import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization

/// Answers the requests of the fuzzer's one session with the responses the current input chose,
/// in order, repeating the last, and records the requests it receives.
///
/// The library's test support isn't a product, so the fuzzer carries this minimal stub. Inputs run
/// one at a time, so one shared set of answers at a time is enough.
final class StubProtocol: URLProtocol {
    /// What a request is answered with: an HTTP response's status, header fields and body,
    /// or, by `form`, the body alone in a plain URLResponse, or a transport failure.
    struct Answer: Sendable {
        var status: Int
        var headerFields: [String: String]
        var body: Data
        var form: Form = .http
    }

    /// How a request is answered.
    enum Form: Sendable, Equatable {
        case http
        case notHTTP
        case failure(URLError.Code)
    }

    /// A request as it arrived, with its body read out of whichever form the session gave it in.
    struct Received: Sendable {
        var request: URLRequest
        var body: Data
    }

    // Behind a Mutex: URLProtocol's methods are synchronous, and URLSession calls them on its own
    // threads while the fuzzer's thread waits for the result.
    private static let state = Mutex<(answers: [Answer], received: [Received])>(([Answer(status: 200, headerFields: [:], body: Data())], []))

    /// Answers requests from now on with `answers` in order, the last answering every request
    /// after it, forgetting the requests received so far.
    ///
    /// - Precondition: `answers` is not empty.
    static func reset(answering answers: [Answer]) {
        state.withLock { $0 = (answers, []) }
    }

    /// The requests received since the last ``reset(answering:)``, oldest first.
    static var received: [Received] {
        state.withLock { $0.received }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let client, let url = request.url else { return }
        let received = Received(request: request, body: request.sentBody)
        let answer = Self.state.withLock { state in
            state.received.append(received)
            return state.answers[min(state.received.count, state.answers.count) - 1]
        }
        let response: URLResponse
        switch answer.form {
        case .http:
            guard let httpResponse = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headerFields) else {
                client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            response = httpResponse
        case .notHTTP:
            response = URLResponse(url: url, mimeType: nil, expectedContentLength: answer.body.count, textEncodingName: nil)
        case .failure(let code):
            client.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: answer.body)
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension URLRequest {
    // Apple's URLSession hands a protocol the body as a stream, Linux's as `httpBody`; neither
    // hands over anything for an empty body, so an absent body reads as an empty one. Duplicated
    // from RESTServiceTestSupport, which isn't a product the fuzzer can import.
    fileprivate var sentBody: Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return body }
            body.append(buffer, count: count)
        }
    }
}
