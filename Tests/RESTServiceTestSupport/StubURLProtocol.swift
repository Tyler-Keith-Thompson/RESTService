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

    // The task holding a gated stub's answer, cancelled when the session stops loading so a
    // cancelled request is never answered. Behind a Mutex because URLSession calls startLoading
    // and stopLoading synchronously, and may call them from different threads.
    private let held = Mutex<Task<Void, Never>?>(nil)

    override func startLoading() {
        guard let client else { return }
        load(request, client: client)
    }

    override func stopLoading() {
        held.withLock { $0?.cancel() }
    }

    fileprivate func load(_ request: URLRequest, client: any URLProtocolClient) {
        guard let stub = StubRegistry.receive(request, session: ObjectIdentifier(Self.self)) else {
            client.urlProtocol(self, didFailWithError: request.unstubbedError)
            return
        }
        guard let gate = stub.gate else {
            answer(request, client: client, with: stub)
            return
        }
        // startLoading can't await, so the wait happens in a task. URLProtocol isn't Sendable,
        // but URLSession accepts a protocol's answer from any thread, and this task touches the
        // protocol only to answer, which it skips once stopLoading has cancelled it.
        nonisolated(unsafe) let unsafeSelf = self
        held.withLock { held in
            held = Task {
                do {
                    try await gate.hold()
                    try Task.checkCancellation()
                } catch {
                    return
                }
                unsafeSelf.answer(request, client: client, with: stub)
            }
        }
    }
}

extension StubURLProtocol {
    // Answers `request` rather than `self.request`: on Linux one instance loads every request of a
    // redirect chain, and a redirect starts from the request it answers, as
    // swift-corelibs-foundation's starts from the task's current request.
    fileprivate func answer(_ request: URLRequest, client: any URLProtocolClient, with stub: NetworkStub) {
        let response: URLResponse
        let body: Data
        switch stub.answer {
        case .response(let stubbed):
            guard let httpResponse = stub.httpURLResponse(for: stubbed) else {
                client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            (response, body) = (httpResponse, stubbed.body)
        case .notHTTP(let data):
            response = URLResponse(url: stub.url, mimeType: nil, expectedContentLength: data.count, textEncodingName: nil)
            body = data
        case .failure(let error):
            client.urlProtocol(self, didFailWithError: error)
            return
        case .redirect(let status, let location):
            // A relative location is sent as written, and followed resolved against the URL that
            // answered, as RFC 9110 §10.2.2 has a recipient resolve one.
            guard let target = URL(string: location.absoluteString, relativeTo: stub.url)?.absoluteURL,
                let redirect = HTTPURLResponse(httpResponse: HTTPResponse(status: status, headerFields: [.location: location.absoluteString]), url: stub.url)
            else {
                client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            self.redirect(client, with: redirect, to: request.redirected(to: target, status: status))
            return
        }
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: body)
        client.urlProtocolDidFinishLoading(self)
    }
}

extension StubURLProtocol {
    #if canImport(Darwin)
    // Apple's URLSession follows a redirect a protocol reports: it asks the task's delegate, then
    // loads the request the delegate returns in a new protocol instance. If the delegate refuses,
    // the redirect is the answer, and it has to be delivered then, as a protocol that loaded it
    // would. URLProtocolClient's report returns nothing, so the stub learns the decision from the
    // session's delegate, StubSessionDelegate, which passes a refusal on to URLSession only after
    // this protocol has delivered the 3xx. A followed redirect is only reported.
    // A probe on macOS 27 ruled out three other ways. Reporting and then delivering the 3xx at
    // once let the session take the 3xx before following: under load, 31 of 200 runs of 50
    // followed redirects ended at the 307 after one request. Reporting alone makes a refused
    // task hang: it is marked completed, but no answer ever comes. Failing with
    // NSUserCancelledError afterwards, as Apple's CustomHTTPProtocol sample does, makes a refused
    // task fail with that error. And stopLoading can tell a refusal apart, since
    // task.currentRequest is still this request, but by then the session ignores any answer,
    // whether it is sent at once or later.
    fileprivate func redirect(_ client: any URLProtocolClient, with response: HTTPURLResponse, to redirected: URLRequest) {
        if let task {
            // URLSession accepts a protocol's answer from any thread, as `startLoading` notes for
            // gated stubs; this one comes on the delegate's, before the session hears the refusal.
            nonisolated(unsafe) let unsafeSelf = self
            StubRegistry.awaitDecision(onRedirectOf: task.taskIdentifier, session: ObjectIdentifier(Self.self)) {
                client.urlProtocol(unsafeSelf, didReceive: response, cacheStoragePolicy: .notAllowed)
                client.urlProtocol(unsafeSelf, didLoad: Data())
                client.urlProtocolDidFinishLoading(unsafeSelf)
            }
        }
        client.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
    }
    #else
    // swift-corelibs-foundation 6.4.3 traps when a protocol reports a redirect
    // (URLSessionTask.swift:1402-1403: "doesn't currently handle redirects directly"); its own
    // HTTP protocol follows one within the task instead. So this one does what that protocol
    // does (HTTPURLProtocol.swift:472-501, 704-714): it asks `task.delegate` (the task's own,
    // else the session's), and loads the request the delegate returns as it is, or the request
    // unchanged when there is no delegate; a refused redirect is the answer.
    fileprivate func redirect(_ client: any URLProtocolClient, with response: HTTPURLResponse, to redirected: URLRequest) {
        guard let task, let delegate = task.delegate, let session = StubRegistry.session(ObjectIdentifier(Self.self)) else {
            load(redirected, client: client)
            return
        }
        // The delegate answers on any thread; URLSession accepts a protocol's answer from any
        // thread, as `startLoading` notes for gated stubs.
        nonisolated(unsafe) let unsafeSelf = self
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: redirected) { followed in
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

/// The stubs of every stubbed session, and the requests each has received, by the session's
/// protocol class.
enum StubRegistry {
    /// One stubbed session's stubs, and the requests it has received and their bodies, oldest
    /// first.
    private struct Session {
        var stubs: [NetworkStub]
        // The session, once made, held weakly so the registry doesn't keep it alive; Linux's
        // redirects need it to ask the delegate.
        weak var session: URLSession?
        var receivedRequests: [HTTPRequest] = []
        // Beside the requests rather than in a value holding both, so `receivedRequests` stays a
        // list of HTTPRequest that tests read directly (`.map(\.method)`). Each body is appended
        // with its request, under the same lock, so the two lists never fall out of step.
        var receivedBodies: [Data] = []
        #if canImport(Darwin)
        // What delivers each reported redirect if its delegate refuses it, by task identifier,
        // until the delegate decides.
        var refusals: [Int: @Sendable () -> Void] = [:]
        #endif
    }

    // Shared by every stubbed session, as URLSession reaches the protocol only through its class.
    // Behind a Mutex rather than in an actor: URLProtocol's methods are synchronous, so they can't
    // await an actor. Entries stay for the life of the test process, which is short, and a session's
    // stubs and requests are a few values.
    private static let registry = Mutex<(next: UInt64, sessions: [ObjectIdentifier: Session])>((0, [:]))

    /// Registers `stubs` under a protocol class no other session has, and returns that class.
    static func register(_ stubs: [NetworkStub]) -> URLProtocol.Type {
        registry.withLock { registry in
            let protocolClass = SessionKey.protocolClass(for: registry.next)
            registry.next += 1
            registry.sessions[ObjectIdentifier(protocolClass)] = Session(stubs: stubs)
            return protocolClass
        }
    }

    /// Records `session` as the session whose protocol class has identity `protocolClass`.
    static func attach(_ session: URLSession, to protocolClass: ObjectIdentifier) {
        registry.withLock { registry in
            registry.sessions[protocolClass]?.session = session
        }
    }

    /// The session whose protocol class has identity `protocolClass`, while it exists.
    static func session(_ protocolClass: ObjectIdentifier) -> URLSession? {
        registry.withLock { $0.sessions[protocolClass]?.session }
    }

    /// Records `request` as received by `session`, and returns the first of the session's stubs
    /// that matches it, used up when a later one matches too.
    static func receive(_ request: URLRequest, session: ObjectIdentifier) -> NetworkStub? {
        let body = request.sentBody
        return registry.withLock { registry in
            // A request URLSession hands a protocol has a method and an absolute URL, so it
            // converts; one that didn't would go unrecorded and fail the test that reads it.
            if let httpRequest = request.httpRequest {
                registry.sessions[session]?.receivedRequests.append(httpRequest)
                registry.sessions[session]?.receivedBodies.append(body)
            }
            let stubs = registry.sessions[session]?.stubs ?? []
            let matching = stubs.indices.filter { stubs[$0].matches(request) }
            guard let first = matching.first else { return nil }
            if matching.count > 1 {
                registry.sessions[session]?.stubs.remove(at: first)
            }
            return stubs[first]
        }
    }

    #if canImport(Darwin)
    /// Keeps `deliver`, which delivers the redirect that task `task` of `session` reported, until
    /// the delegate decides on that redirect.
    static func awaitDecision(onRedirectOf task: Int, session: ObjectIdentifier, deliver: @escaping @Sendable () -> Void) {
        registry.withLock { $0.sessions[session]?.refusals[task] = deliver }
    }

    /// Records the delegate's decision on the redirect that task `task` of `session` reported,
    /// and delivers the redirect if the delegate refused it.
    static func decide(onRedirectOf task: Int, session: ObjectIdentifier, refused: Bool) {
        let deliver = registry.withLock { $0.sessions[session]?.refusals.removeValue(forKey: task) }
        // Outside the lock: delivering calls into URLSession, which may call the protocol back.
        if refused {
            deliver?()
        }
    }
    #endif

    /// The requests `session` has received, oldest first; none for a session that isn't stubbed.
    static func receivedRequests(session: ObjectIdentifier) -> [HTTPRequest] {
        registry.withLock { $0.sessions[session]?.receivedRequests ?? [] }
    }

    /// The bodies of the requests `session` has received, oldest first; none for a session that
    /// isn't stubbed.
    static func receivedBodies(session: ObjectIdentifier) -> [Data] {
        registry.withLock { $0.sessions[session]?.receivedBodies ?? [] }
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

    fileprivate func httpURLResponse(for response: StubbedResponse) -> HTTPURLResponse? {
        HTTPURLResponse(httpResponse: HTTPResponse(status: response.status, headerFields: response.headerFields), url: url)
    }
}

extension URLRequest {
    // The request a redirect makes of this one: every header field kept, as
    // swift-corelibs-foundation keeps them (HTTPURLProtocol.swift:552-575), and the method and
    // body changed as both platforms change them for these statuses.
    fileprivate func redirected(to location: URL, status: HTTPResponse.Status) -> URLRequest {
        var request = self
        request.url = location
        if status.code == 303 && httpMethod != "HEAD" || [301, 302].contains(status.code) && httpMethod == "POST" {
            request.httpMethod = "GET"
            request.httpBody = nil
            request.httpBodyStream = nil
        } else if let body = httpBodyStream.map({ _ in sentBody }) {
            // Apple's URLSession hands a protocol the body as a stream, which reading it uses up.
            request.httpBodyStream = nil
            request.httpBody = body
        }
        return request
    }

    // Apple's URLSession hands a protocol the body as a stream, Linux's as `httpBody`; neither
    // hands over anything for an empty body, so an absent body reads as an empty one.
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
