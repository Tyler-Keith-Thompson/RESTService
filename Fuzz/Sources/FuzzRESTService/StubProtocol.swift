import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization

/// Answers every request of the fuzzer's one session with the response the current input chose,
/// and records the requests it receives.
///
/// The library's test support isn't a product, so the fuzzer carries this minimal stub. Inputs run
/// one at a time, so one shared answer at a time is enough.
final class StubProtocol: URLProtocol {
    /// The status, header fields and body every request is answered with.
    struct Answer: Sendable {
        var status: Int
        var headerFields: [String: String]
        var body: Data
    }

    // Behind a Mutex: URLProtocol's methods are synchronous, and URLSession calls them on its own
    // threads while the fuzzer's thread waits for the result.
    private static let state = Mutex<(answer: Answer, received: [URLRequest])>((Answer(status: 200, headerFields: [:], body: Data()), []))

    /// Answers requests from now on with `answer`, forgetting the requests received so far.
    static func reset(answering answer: Answer) {
        state.withLock { $0 = (answer, []) }
    }

    /// The requests received since the last ``reset(answering:)``, oldest first.
    static var received: [URLRequest] {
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
        let answer = Self.state.withLock { state in
            state.received.append(request)
            return state.answer
        }
        guard let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headerFields) else {
            client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: answer.body)
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
