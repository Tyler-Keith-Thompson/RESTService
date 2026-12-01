import Afluent
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import HTTPTypesFoundation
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
        let urlRequest = try URLRequest(sending: request, body: body)
        // HTTPTypesFoundation's bridge makes a URLRequest only from a request with a URL, so this
        // never throws; it is checked rather than unwrapped so a bridge that changes can't trap.
        guard let sentURL = urlRequest.url else { throw RESTServiceError.invalidRequest }
        let answer: (data: Data, response: URLResponse)
        do {
            answer = try await session.deferredDataTask(for: urlRequest, delegate: RedirectDelegate(sending: request)).execute()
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
    fileprivate init(sending request: HTTPRequest, body: Data?) throws(RESTServiceError) {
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

extension URLError {
    // URLSession reports the cancellation of its task as URLError(.cancelled), so when the task
    // sending the request is cancelled, the caller gets the CancellationError cancellation means
    // everywhere else, which Afluent's `retry` never retries. A URLError(.cancelled) the task
    // didn't ask for (the session was invalidated) is a failure like any other.
    //
    // Only the codes Apple documents as no connection made count as never sent: a failed TLS
    // handshake (`secureConnectionFailed`) is left out, as Apple doesn't say whether the request
    // was written, and so is a code that fails the same way every time (`badURL`,
    // `appTransportSecurityRequiresSecureConnection`).
    fileprivate var failure: any Error {
        switch code {
        case .cancelled where Task.isCancelled: CancellationError()
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .notConnectedToInternet,
             .dataNotAllowed, .internationalRoamingOff, .callIsActive: TransportFailure.notSent
        case .timedOut: TransportFailure.timedOut
        case .networkConnectionLost: TransportFailure.connectionLost
        default: TransportFailure.other
        }
    }
}
