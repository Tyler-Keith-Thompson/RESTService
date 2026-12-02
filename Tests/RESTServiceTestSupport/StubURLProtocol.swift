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

    #if !canImport(Darwin)
    // How many redirects this instance has followed. On Linux one instance loads a task's whole
    // redirect chain, as `redirect` notes, so this counts the task's, as
    // swift-corelibs-foundation's HTTP protocol counts its own. Behind a Mutex because the
    // delegate answers on any thread.
    fileprivate let redirectCount = Mutex(0)
    #endif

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
        case .rawHeaderFields(let status, let headerFields, let data):
            guard let httpResponse = HTTPURLResponse(url: stub.url, statusCode: status.code, httpVersion: "HTTP/1.1", headerFields: headerFields) else {
                client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            (response, body) = (httpResponse, data)
        case .notHTTP(let data):
            response = URLResponse(url: stub.url, mimeType: nil, expectedContentLength: data.count, textEncodingName: nil)
            body = data
        case .failure(let error):
            client.urlProtocol(self, didFailWithError: error)
            return
        case .streamed(let stubbed, let chunks, let ending):
            guard let httpResponse = stub.httpURLResponse(for: stubbed) else {
                client.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
            deliver(chunks, endingWith: ending, client: client)
            return
        case .stalled:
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
    // Each piece in a call of its own, so the session hands each on as it arrives. Pieces behind a
    // gate wait in a task, as a gated answer does, which stopLoading cancels, so a request the
    // session stopped gets nothing more. The task replaces any that held the answer's head: that
    // one has finished its wait, and is answering from this call.
    fileprivate func deliver(_ chunks: [StubbedChunk], endingWith ending: URLError?, client: any URLProtocolClient) {
        // URLSession accepts a protocol's answer from any thread, as `load` notes for gated stubs.
        nonisolated(unsafe) let unsafeSelf = self
        held.withLock { held in
            held = Task {
                #if !canImport(Darwin)
                // swift-corelibs-foundation 6.4.3 keeps only the last piece a protocol loads for
                // a completion-handler task: its client's `urlProtocol(_:didLoad:)` sets the
                // protocol's response data to that piece rather than appending it
                // (URLSessionTask.swift:1314-1315), and its own HTTP protocol gathers the whole
                // body before loading it. So a body that finishes is loaded as one piece once
                // every gate has opened. One that fails is still loaded piece by piece: the task
                // fails, so its completion handler gets the error and none of the data.
                var gathered = Data()
                #endif
                for chunk in chunks {
                    if let gate = chunk.gate {
                        do {
                            try await gate.hold()
                            try Task.checkCancellation()
                        } catch {
                            return
                        }
                    }
                    #if !canImport(Darwin)
                    guard ending != nil else {
                        gathered.append(chunk.data)
                        continue
                    }
                    #endif
                    client.urlProtocol(unsafeSelf, didLoad: chunk.data)
                }
                if let ending {
                    client.urlProtocol(unsafeSelf, didFailWithError: ending)
                } else {
                    #if !canImport(Darwin)
                    client.urlProtocol(unsafeSelf, didLoad: gathered)
                    #endif
                    client.urlProtocolDidFinishLoading(unsafeSelf)
                }
            }
        }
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
    //
    // That protocol also ends a chain that would follow its 21st redirect with
    // NSURLErrorHTTPTooManyRedirects, before asking the delegate (HTTPURLProtocol.swift:458-470:
    // "This value mirrors Darwin"), so this one does too, and a redirect cycle ends as it would
    // over the network.
    fileprivate func redirect(_ client: any URLProtocolClient, with response: HTTPURLResponse, to redirected: URLRequest) {
        let redirects = redirectCount.withLock { count in
            count += 1
            return count
        }
        guard redirects <= 20 else {
            client.urlProtocol(self, didFailWithError: URLError(.httpTooManyRedirects))
            return
        }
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
        // The URLRequests themselves, appended with the others, for what an HTTPRequest doesn't
        // carry, such as `httpShouldHandleCookies`.
        var receivedURLRequests: [URLRequest] = []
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
        let stub = registry.withLock { registry -> NetworkStub? in
            let stubs = registry.sessions[session]?.stubs ?? []
            let matching = stubs.indices.filter { stubs[$0].matches(request) }
            guard let first = matching.first else { return nil }
            if matching.count > 1 {
                registry.sessions[session]?.stubs.remove(at: first)
            }
            return stubs[first]
        }
        // Read outside the lock, as reading waits for the body's producer; the stub decides how
        // much of it is read.
        let body = request.sentBody(upTo: stub?.bodyReadLimit)
        registry.withLock { registry in
            // A request URLSession hands a protocol has a method and an absolute URL, so it
            // converts; one that didn't would go unrecorded and fail the test that reads it.
            if let httpRequest = request.httpRequest {
                registry.sessions[session]?.receivedRequests.append(httpRequest)
                registry.sessions[session]?.receivedBodies.append(body)
                registry.sessions[session]?.receivedURLRequests.append(request)
            }
        }
        return stub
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

    /// The URLRequests behind the requests `session` has received, oldest first; none for a
    /// session that isn't stubbed.
    static func receivedURLRequests(session: ObjectIdentifier) -> [URLRequest] {
        registry.withLock { $0.sessions[session]?.receivedURLRequests ?? [] }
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

    // How many bytes of a matching request's body the stub reads; `nil` for all of them.
    fileprivate var bodyReadLimit: Int? {
        guard case .stalled(let count) = answer else { return nil }
        return count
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
        sentBody(upTo: nil)
    }

    // Reads the body to its end, or only its first `limit` bytes, leaving the stream open and
    // the rest unread, as a server that stalls partway through an upload does.
    fileprivate func sentBody(upTo limit: Int?) -> Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open()
        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let wanted = min(buffer.count, (limit ?? .max) - body.count)
            guard wanted > 0 else { return body }
            let count = stream.read(&buffer, maxLength: wanted)
            guard count > 0 else {
                stream.close()
                return body
            }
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
