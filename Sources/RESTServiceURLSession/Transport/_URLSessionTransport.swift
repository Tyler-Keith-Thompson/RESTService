import Afluent
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import HTTPTypesFoundation
import OpenAPIRuntime
import RESTService

// The leading underscore keeps the conformer out of autocomplete, so callers reach for the
// protocol and resolve it from `Container.RESTServiceURLSessionTransport`.
/// The transport that sends requests over a `URLSession`.
struct _URLSessionTransport: RESTServiceTransport {
    /// The session requests go over.
    let session: URLSession

    /// A transport sending requests over `session`.
    init(session: URLSession) {
        self.session = session
    }

    // Sent in a data task of its own rather than through HTTPTypesFoundation's
    // `URLSession.data(for:)` and `upload(for:from:)`, which return the same pair: theirs throw a
    // private conversion error, where callers need `invalidRequest` and `notHTTPResponse`, and a
    // body would go as an upload task. The task's delegate, not the session's, takes the fields
    // the client generated off a redirect to another origin, so the caller's session and its
    // delegate stay theirs.
    func send(_ request: HTTPRequest, body: Data?) async throws -> RESTServiceResponse {
        try await send(request, body: body, delegate: RedirectDelegate(sending: request))
    }

    // Apple's URLSession hands a task's own delegate each piece of the response's body as it
    // arrives, and reads the request's body from a stream as it sends it, so both stream there.
    // swift-corelibs-foundation 6.4.3 can't stream either for a session it didn't make: it hands
    // the body's pieces only to the session's delegate, never a task's
    // (URLSession.swift:663-684, URLSessionTask.swift:1328-1336), and that delegate is the
    // caller's; and it reads a request's body stream on the thread that drives every transfer of
    // the session, ending the body at the first read with nothing available
    // (BodySource.swift:75-78), and has no bound stream pair to feed it (Stream.swift:311-323
    // compiles it out). So on Linux both bodies are collected: the request's before it is sent,
    // and the response's before this returns.
    //
    // Uploads from files and downloads to files take this path too, so on Linux a file passes
    // through memory. swift-corelibs-foundation 6.4.3's file tasks can't stand in through a
    // caller's session, for four reasons. Only `upload(for:fromFile:delegate:)` and
    // `download(for:delegate:)` report progress to a delegate of ours (NativeProtocol.swift:130-185;
    // a task made with `.callDelegate` reports to the session's, URLSession.swift:663-685), and
    // both leave `task.delegate` unset, so a redirect goes to the caller's delegate or is followed
    // with every field (HTTPURLProtocol.swift:474, URLSessionTask.swift:105-106), past
    // RedirectDelegate. Given a download delegate, which is what reports progress, a download
    // task writes each piece of the body to its file twice: once to report it
    // (NativeProtocol.swift:143-147) and again through its file drain (NativeProtocol.swift:118-119,
    // TransferState.swift:185-189). A download task served by a URLProtocol other than its own
    // HTTP one never writes the file (URLSessionTask.swift:1314-1332) nor sets its location
    // (NativeProtocol.swift:283-291 alone does), so `download(for:)` force-unwraps a nil location
    // (URLSession.swift:849). And an upload task's file body (NativeProtocol.swift:382) never
    // reaches such a protocol at all. Revisit when a release fixes these.
    func stream(_ request: HTTPRequest, body: HTTPBody?) async throws -> RESTServiceStreamedResponse {
        // A body known to be empty is no content, sent as no body, as `send` sends an empty one.
        let content = body.flatMap { $0.length == .known(0) ? nil : $0 }
        #if canImport(Darwin)
        return try await StreamingExchange(session: session, request: request, content: content).start()
        #else
        var data: Data?
        if let content {
            data = try await Data(collecting: content, upTo: .max)
        }
        let answer = try await send(request, body: data, delegate: RedirectDelegate(sending: request, streamingContent: content != nil))
        return RESTServiceStreamedResponse(response: answer.response, body: HTTPBody(answer.data), url: answer.url)
        #endif
    }

    private func send(_ request: HTTPRequest, body: Data?, delegate: RedirectDelegate) async throws -> RESTServiceResponse {
        let urlRequest = try URLRequest(sending: request, body: body)
        // HTTPTypesFoundation's bridge makes a URLRequest only from a request with a URL, so this
        // never throws; it is checked rather than unwrapped so a bridge that changes can't trap.
        guard let sentURL = urlRequest.url else { throw RESTServiceError.invalidRequest }
        #if !canImport(Darwin)
        // swift-corelibs-foundation 6.4.3 sets the cookies the session stores for the URL on
        // every request as it makes the task (URLSession.swift:538-540,
        // Configuration.swift:113-124), whatever the request's `httpShouldHandleCookies` says, so
        // a TRACE would carry them, which RFC 9110 §9.3.8 forbids. Nothing the transport hands the
        // session stops that, so such a TRACE isn't sent. Sending it over a session the transport
        // makes from a copy of the caller's configuration with `httpShouldSetCookies` off was
        // rejected: the caller's delegate would hear from a session that isn't theirs, and every
        // TRACE would make and invalidate a session. A cookie stored for the URL after this check
        // and before the task is made would still go, as the session's public API can't check
        // and make the task in one step. A redirect gets no stored cookies there
        // (HTTPURLProtocol.swift:704-714).
        guard request.method != .trace || !session.setsStoredCookies(on: urlRequest) else {
            throw RESTServiceError.invalidRequest
        }
        #endif
        let answer: (data: Data, response: URLResponse)
        do {
            answer = try await session.deferredDataTask(for: urlRequest, delegate: delegate).execute()
        } catch let error as URLError {
            throw error.failure
        }
        // Only an HTTP response has a status; any other URLResponse (a file: URL's, say) is no
        // answer to an HTTP request.
        guard let httpURLResponse = answer.response as? HTTPURLResponse, let response = httpURLResponse.receivedHTTPResponse else {
            throw RESTServiceError.notHTTPResponse
        }
        // The response's URL is the last one a redirect reached. Every public HTTPURLResponse
        // initializer takes a URL, so it is never nil here; it is optional only in Foundation's
        // signature. The URL the request was sent to stands in for it rather than a force unwrap,
        // so a Foundation that one day gives nil can't trap.
        return RESTServiceResponse(data: answer.data, response: response, url: httpURLResponse.url ?? sentURL)
    }
}

extension URLRequest {
    // A request modifier may remove the scheme, authority or path, which leaves no URL to send to,
    // or supply the authority a URL like `https:///users` lacked. HTTPTypes gives an OPTIONS
    // request for `*` no URL either, and URLSession has no way to send one.
    init(sending request: HTTPRequest, body: Data?) throws(RESTServiceError) {
        // RFC 9110 §9.3.6 gives CONNECT a request-target "consisting of only the host and port
        // number of the tunnel destination", and RFC 9112 §3.2.3 says a client "MUST send only the
        // host and port". URLSession sends every method to a URL's path, and a data task can't
        // carry a tunnel, nor an extended CONNECT's stream (HTTPTypesFoundation would rewrite a
        // "websocket" one into a GET to a ws: URL). So every CONNECT throws. The client refuses
        // one before it reaches a transport; this transport refuses one too, as anyone may call
        // it directly.
        guard request.method != .connect else { throw .invalidRequest }
        // An empty authority (`https:///users`) names no host. Apple's URLRequest bridge refuses
        // it, but on Linux it builds a URL that a session would try to send.
        guard request.authority?.isEmpty != true else { throw .invalidRequest }
        guard var urlRequest = URLRequest(httpRequest: request) else {
            throw .invalidRequest
        }
        urlRequest.httpBody = body
        // RFC 9110 §9.3.8: "A client MUST NOT generate fields in a TRACE request containing
        // sensitive data that might be disclosed by the response. For example, it would be
        // foolish for a user agent to send stored user credentials (Section 11) or cookies
        // [COOKIE] in a TRACE request." So a TRACE leaves out the cookies the session stores for
        // its URL. Apple's URLSession honors this per request, and keeps it on the request a
        // redirect makes; a Cookie the request sets itself is still sent, as the caller chose
        // it. swift-corelibs-foundation 6.4.3 never reads it (it reads only the session's
        // `httpShouldSetCookies`, Configuration.swift:113-124), so the transport refuses such a
        // TRACE there instead.
        if request.method == .trace {
            urlRequest.httpShouldHandleCookies = false
        }
        self = urlRequest
    }
}

#if !canImport(Darwin)
extension URLSession {
    // Decided as swift-corelibs-foundation 6.4.3 decides it when it makes a task
    // (Configuration.swift:113-124).
    fileprivate func setsStoredCookies(on request: URLRequest) -> Bool {
        let configuration = configuration
        guard configuration.httpShouldSetCookies, let url = request.url,
            let cookies = configuration.httpCookieStorage?.cookies(for: url)
        else { return false }
        return HTTPCookie.requestHeaderFields(with: cookies)["Cookie"]?.isEmpty == false
    }
}
#endif
