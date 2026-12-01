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
        let answer: (data: Data, response: URLResponse)
        do {
            answer = try await session.deferredDataTask(for: urlRequest, delegate: delegate).execute()
        } catch let error as URLError {
            throw error.failure
        }
        // Only an HTTP response has a status; any other URLResponse (a file: URL's, say) is no
        // answer to an HTTP request.
        guard let httpURLResponse = answer.response as? HTTPURLResponse, let response = httpURLResponse.httpResponse else {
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
        self = urlRequest
    }
}
