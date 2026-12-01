import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization

/// Answers the requests of the fuzzer's one session with the responses the current input chose,
/// in order, repeating the last, and records the requests it receives. A redirect's answer has
/// the session follow it, so the request it makes takes the next answer.
///
/// The library's test support isn't a product, so the fuzzer carries this minimal stub. Inputs run
/// one at a time, so one shared set of answers at a time is enough.
final class StubProtocol: URLProtocol {
    /// What a request is answered with: an HTTP response's status, header fields and body,
    /// or, by `form`, the body alone in a plain URLResponse, a transport failure, or a redirect
    /// with `status` (a 301, 302 or 303, which may make a GET, or a 307 or 308, which keep the
    /// method and body).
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
        /// A redirect whose `Location` is this reference, resolved against the request's URL.
        case redirect(String)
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
        guard let client else { return }
        load(request, client: client)
    }

    override func stopLoading() {}

    fileprivate func load(_ request: URLRequest, client: any URLProtocolClient) {
        guard let url = request.url else { return }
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
        case .redirect(let location):
            guard let target = URL(string: location, relativeTo: url)?.absoluteURL,
                let redirect = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: ["Location": location])
            else {
                client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            // Every header field kept, as swift-corelibs-foundation keeps them, and the method and
            // body changed as both platforms change them: a 303, or a 301 or 302 answering a POST,
            // makes a GET without a body; any other redirect keeps the method and the body, which
            // reading the stream used up.
            var redirected = request
            redirected.url = target
            redirected.httpBodyStream = nil
            let method = request.httpMethod ?? "GET"
            if answer.status == 303 && method != "HEAD" || [301, 302].contains(answer.status) && method == "POST" {
                redirected.httpMethod = "GET"
                redirected.httpBody = nil
            } else {
                redirected.httpBody = received.body.isEmpty ? nil : received.body
            }
            self.redirect(client, with: redirect, to: redirected)
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: answer.body)
        client.urlProtocolDidFinishLoading(self)
    }
}

// The two paths of RESTServiceTestSupport's StubURLProtocol, duplicated because the fuzzer can't
// import it.
extension StubProtocol {
    #if canImport(Darwin)
    // Apple's URLSession follows a redirect a protocol reports: it asks the task's delegate, stops
    // this protocol and loads the request the delegate returns in a new instance. Nothing in the
    // fuzzer refuses a redirect, so the redirect is never also delivered as the answer, as
    // StubURLProtocol delivers a refused one: delivered at once, the session sometimes takes that
    // answer before following, ending the task at the 3xx.
    fileprivate func redirect(_ client: any URLProtocolClient, with response: HTTPURLResponse, to redirected: URLRequest) {
        client.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
    }
    #else
    // swift-corelibs-foundation 6.4.3 traps when a protocol reports a redirect, so this one asks
    // `task.delegate` itself, as its own HTTP protocol does, and loads the request the delegate
    // returns; a refused redirect is the answer.
    fileprivate func redirect(_ client: any URLProtocolClient, with response: HTTPURLResponse, to redirected: URLRequest) {
        guard let task, let delegate = task.delegate else {
            load(redirected, client: client)
            return
        }
        // URLSession accepts a protocol's answer from any thread.
        nonisolated(unsafe) let unsafeSelf = self
        delegate.urlSession(FuzzRESTService.session, task: task, willPerformHTTPRedirection: response, newRequest: redirected) { followed in
            guard let followed else {
                client.urlProtocol(unsafeSelf, didReceive: response, cacheStoragePolicy: .notAllowed)
                client.urlProtocol(unsafeSelf, didLoad: Data())
                client.urlProtocolDidFinishLoading(unsafeSelf)
                return
            }
            unsafeSelf.load(followed, client: client)
        }
    }
    #endif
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
