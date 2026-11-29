import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import HTTPTypesFoundation
import Synchronization

/// Answers one stubbed session's requests from the stubs registered for it.
///
/// URLSession creates protocol instances itself, from a class in its configuration, so a session's
/// stubs can't be handed to an instance. Each session instead gets a class of its own,
/// `StubURLProtocol<Key>` with a `Key` no other session has, and the class finds its stubs by its
/// own identity. A header naming the session would be simpler, but Linux's Foundation adds a
/// configuration's headers only after it has picked the protocol, so the protocol never sees it.
final class StubURLProtocol<Key>: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let client else { return }
        guard let stub = StubRegistry.takeStub(for: request, session: ObjectIdentifier(Self.self)) else {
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
}

/// The stubs of every stubbed session, by the session's protocol class.
enum StubRegistry {
    // Shared by every stubbed session, as URLSession reaches the protocol only through its class.
    // Behind a Mutex rather than in an actor: URLProtocol's methods are synchronous, so they can't
    // await an actor. Entries stay for the life of the test process, which is short, and a session's
    // stubs are a few values.
    private static let registry = Mutex<(next: UInt64, stubs: [ObjectIdentifier: [NetworkStub]])>((0, [:]))

    /// Registers `stubs` under a protocol class no other session has, and returns that class.
    static func register(_ stubs: [NetworkStub]) -> URLProtocol.Type {
        registry.withLock { registry in
            let protocolClass = SessionKey.protocolClass(for: registry.next)
            registry.next += 1
            registry.stubs[ObjectIdentifier(protocolClass)] = stubs
            return protocolClass
        }
    }

    /// The first stub of `session` that matches `request`, used up when a later one matches too.
    static func takeStub(for request: URLRequest, session: ObjectIdentifier) -> NetworkStub? {
        registry.withLock { registry in
            let stubs = registry.stubs[session] ?? []
            let matching = stubs.indices.filter { stubs[$0].matches(request) }
            guard let first = matching.first else { return nil }
            if matching.count > 1 {
                registry.stubs[session]?.remove(at: first)
            }
            return stubs[first]
        }
    }
}

/// Types that spell a number in binary, one generic layer per bit, so each number names a distinct
/// `StubURLProtocol<Key>`: Swift can't declare a class at run time, but it can instantiate a
/// generic one with a new argument.
private enum SessionKey {
    enum End {}
    enum Zero<Rest> {}
    enum One<Rest> {}

    static func protocolClass(for number: UInt64) -> URLProtocol.Type {
        func protocolClass<Rest>(_: Rest.Type, remaining: UInt64) -> URLProtocol.Type {
            guard remaining > 0 else { return StubURLProtocol<Rest>.self }
            return remaining & 1 == 0
                ? protocolClass(Zero<Rest>.self, remaining: remaining >> 1)
                : protocolClass(One<Rest>.self, remaining: remaining >> 1)
        }
        return protocolClass(End.self, remaining: number)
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
