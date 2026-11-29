import Foundation
import HTTPTypes
import HTTPTypesFoundation
import Synchronization

/// Answers a stubbed session's requests from the stubs registered for that session.
///
/// URLSession creates protocol instances itself, from a class, so a session's stubs can't be handed
/// to an instance. Each session instead carries a header naming its entry in `stubsBySession`, and
/// the protocol looks its stubs up there.
final class StubURLProtocol: URLProtocol {
    static let sessionHeader = "X-RESTService-Stubbed-Session"

    // Shared by every stubbed session, as URLSession reaches the protocol only through its class.
    // Behind a Mutex rather than in an actor: URLProtocol's methods are synchronous, so they can't
    // await an actor. Entries stay for the life of the test process, which is short, and a session's
    // stubs are a few values.
    private static let stubsBySession = Mutex<[String: [NetworkStub]]>([:])

    static func register(_ stubs: [NetworkStub]) -> String {
        let session = UUID().uuidString
        stubsBySession.withLock { $0[session] = stubs }
        return session
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.value(forHTTPHeaderField: sessionHeader) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let client else { return }
        guard let stub = Self.takeStub(for: request) else {
            client.urlProtocol(self, didFailWithError: request.unstubbedError)
            return
        }
        guard let response = stub.httpURLResponse else {
            client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: stub.response.body)
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func takeStub(for request: URLRequest) -> NetworkStub? {
        guard let session = request.value(forHTTPHeaderField: sessionHeader) else { return nil }
        return stubsBySession.withLock { stubsBySession in
            let stubs = stubsBySession[session] ?? []
            let matching = stubs.indices.filter { stubs[$0].matches(request) }
            guard let first = matching.first else { return nil }
            if matching.count > 1 {
                stubsBySession[session]?.remove(at: first)
            }
            return stubs[first]
        }
    }
}

extension NetworkStub {
    fileprivate func matches(_ request: URLRequest) -> Bool {
        request.httpMethod == method.rawValue && request.url == url
    }

    fileprivate var httpURLResponse: HTTPURLResponse? {
        HTTPURLResponse(httpResponse: HTTPResponse(status: response.status, headerFields: response.headerFields), url: url)
    }
}

extension URLRequest {
    // A URLError rather than an error type of this module's: URLSession rebuilds the error a
    // protocol fails with as an NSError, which a Swift struct doesn't survive but URLError does,
    // userInfo included.
    fileprivate var unstubbedError: URLError {
        let description = "No stub matches \(httpMethod ?? "GET") \(url?.absoluteString ?? "<no URL>")"
        var userInfo: [String: any Sendable] = [NSLocalizedDescriptionKey: description]
        if let url {
            userInfo[NSURLErrorFailingURLErrorKey] = url
        }
        return URLError(.resourceUnavailable, userInfo: userInfo)
    }
}
