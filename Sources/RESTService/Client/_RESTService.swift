import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import HTTPTypesFoundation
import Logging

// The leading underscore keeps the conformer out of autocomplete, so callers reach for the
// protocol and resolve it from `Container.RESTService`.
struct _RESTService: RESTService {
    /// The base URL, default header fields and session this client sends its requests with.
    let configuration: RESTServiceConfiguration
    /// The logger this client's requests log to.
    let logger: Logger

    func request(
        _ url: URL,
        method: HTTPRequest.Method,
        body: Data?,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        let urlSession = configuration.session
        let logger = self.logger
        // Resolved once, here, rather than in the work: it depends on the URL and the
        // configuration alone, so every execution gets the same target, and the log names the
        // host the request goes to. Whether it can be sent is still checked in the work.
        let target = url.resolved(against: configuration.baseURL)
        // With a base URL, the default fields (an Authorization, say) go only to the base's
        // origin, so an absolute URL or a `//host` reference to another server never receives
        // them. Documenting that they go everywhere was rejected: a leaked token can't be
        // recalled. With no base there is no origin to compare, so they go to every request.
        let sendsDefaults = configuration.baseURL.map { target.hasSameOrigin(as: $0) } ?? true
        // A TRACE gets none of them either: its response echoes the request, so a default
        // Authorization or Cookie would be disclosed, and RFC 9110 §9.3.8 says a client MUST NOT
        // send fields with sensitive data in one. The modifier may still set a field itself, and
        // one that turns a TRACE into another method gets no defaults back, as it was handed none.
        let headerFields = sendsDefaults && method != .trace ? configuration.headerFields : [:]
        // The method and host alone: a path, query or header fields may carry user data (an account
        // ID, an email address), and swift-log has no redaction.
        let requested: Logger.Metadata = ["method": "\(method.rawValue)", "host": "\(target.host ?? "")"]
        // The default header fields seed the request the modifier receives, inside the work so
        // every retry starts from them again, and so the modifier can replace or remove one.
        // Merging them in after the modifier was rejected: no modifier could then remove one.
        //
        // Sent in a data task of its own rather than through HTTPTypesFoundation's
        // `URLSession.data(for:)` and `upload(for:from:)`, which return the same pair: theirs
        // throw a private conversion error, where callers need `invalidRequest` and
        // `notHTTPResponse`, and a body would go as an upload task.
        // The task's delegate, not the session's, takes the fields the client generated off a
        // redirect to another origin, so the caller's session and its delegate stay theirs.
        return DeferredTask {
            try await requestModifier(try HTTPRequest(method: method, checking: target, headerFields: headerFields))
                .removingDefaults(headerFields)
        }
            .tryMap { try Sending(request: $0, body: body) }
            .flatMap { sending in
                urlSession.deferredDataTask(for: sending.urlRequest, delegate: RedirectDelegate(sending: sending.request))
                    .handleEvents(receiveOperation: { logger.debug("Sending request", metadata: sending.urlRequest.logMetadata) })
                    .mapError { ($0 as? URLError)?.failure(sending: sending.request) ?? $0 }
                    .tryMap { try sending.answer(data: $0.data, urlResponse: $0.response) }
            }
            .handleEvents(
                receiveError: { error in
                    // An error status is the server's answer, which callers often expect (a 404
                    // for a lookup) or wait out (a 429), so it is a degraded result, not a failure.
                    if let answered = error as? any HTTPError {
                        logger.notice("Request answered with an error status", metadata: requested.merging(["status": "\(answered.status.code)"]) { $1 })
                    }
                    // An error the request modifier throws is the caller's own, so the caller
                    // decides whether it is worth logging.
                    guard let failure = error as? RESTServiceError else { return }
                    // A notice, as an error status is, rather than an error: this one attempt can't
                    // know whether an operator or the caller retries it and recovers, and an error
                    // record for a failure that was recovered from raises a false alarm. Whoever
                    // gives up last knows the failure is final, and decides how to report it.
                    logger.notice("Request failed", metadata: requested.merging(failure.logMetadata) { $1 })
                },
                // Cancellation is the caller's choice, not a failure.
                receiveCancel: { logger.debug("Request cancelled", metadata: requested) }
            )
    }
}

// The configuration is the factory's parameter, so each client carries its own and clients with
// different configurations live side by side. A configuration (or session) registered on a
// factory of its own was rejected: it gives one configuration per container, not per client.
// Consumers inject the client with the configuration after the factory,
// `@ConstructorInjected(Container.RESTService, configuration) var client: any RESTService`, or
// `@Injected`/`@LazyInjected` the same way. The macro evaluates the configuration as a stored
// property's initial value, so it can't read `self`; a consumer whose instances each need a
// different configuration calls `Container.RESTService(configuration)` in its init instead.
extension Container {
    /// The default ``RESTService/RESTService``, sending its requests with the configuration it
    /// is resolved with.
    ///
    /// Each resolution builds a client with that configuration's base URL, default header
    /// fields and session, and the logger ``RESTServiceLogger`` resolves to then; clients hold no
    /// other state. Pass `RESTServiceConfiguration()` for no base URL, no default fields and
    /// `URLSession.shared`:
    ///
    /// ```swift
    /// let client = Container.RESTService(RESTServiceConfiguration(session: session))
    /// ```
    ///
    /// Tests register a mock for every configuration with `register { _ in mock }`, or resolve
    /// the real client with `useProduction()`, a stubbed session in the configuration and a
    /// logger registered on ``RESTServiceLogger``.
    public static let RESTService = Factory { (configuration: RESTServiceConfiguration) in
        // The logger is injected, not the `private static let logger` the house rules give a type
        // that logs, because the owner asked that an application can send these records to the
        // logging it already uses. Resolved here, as the client is built, so a client logs to the
        // logger registered in the container that built it, however late its work runs.
        _RESTService(configuration: configuration, logger: Container.RESTServiceLogger()) as RESTService
    }
}

extension HTTPRequest {
    // HTTPTypes traps on a URL without a scheme (and on Linux on one URLComponents can't read),
    // so the URL is checked here, where a caller gets an error instead.
    fileprivate init(method: Method, checking url: URL, headerFields: HTTPFields) throws(RESTServiceError) {
        guard url.scheme != nil, URLComponents(url: url, resolvingAgainstBaseURL: true)?.string != nil else {
            throw .invalidRequest
        }
        self.init(method: method, url: url, headerFields: headerFields)
    }
}

extension HTTPRequest {
    // A modifier that turns another method into TRACE got the default fields as its seed, so for
    // a TRACE each seeded field (name and value) still in the request is removed, once per time
    // it was seeded, and every other field stays: one the modifier added, or a default's name it
    // set to a value of its own, is the caller's choice. A field the modifier set to the very
    // value it was seeded with can't be told apart from the default, so it is removed too.
    // Removing every field with a default's name was rejected, as it would drop a value the caller
    // chose; keeping the defaults was rejected, as it would echo a stored credential back.
    fileprivate func removingDefaults(_ seeded: HTTPFields) -> HTTPRequest {
        guard method == .trace, !seeded.isEmpty else { return self }
        var request = self
        for field in seeded {
            if let index = request.headerFields.firstIndex(where: { $0.name == field.name && $0.value == field.value }) {
                request.headerFields.remove(at: index)
            }
        }
        return request
    }
}

extension URL {
    fileprivate func hasSameOrigin(as other: URL) -> Bool {
        Origin(self) == Origin(other)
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
        // "websocket" one into a GET to a ws: URL). So every CONNECT throws. Sending one to the
        // path, built as a GET with its method put back, was rejected: it breaks that MUST.
        guard request.method != .connect else { throw .invalidRequest }
        // An empty authority (`https:///users`) names no host. Apple's URLRequest bridge refuses
        // it, but on Linux it builds a URL that a session would try to send.
        guard request.authority?.isEmpty != true else { throw .invalidRequest }
        // RFC 9110 §9.3.8: a client MUST NOT send content in a TRACE. Content is the body's octets
        // (§6.4), so an empty body is no content, and URLSession sends it as it sends `nil`.
        guard request.method != .trace || body?.isEmpty != false else { throw .invalidRequest }
        guard var urlRequest = URLRequest(httpRequest: request) else {
            throw .invalidRequest
        }
        urlRequest.httpBody = body
        self = urlRequest
    }

    // The method and host that are sent, as `requested` metadata is for the request asked for.
    fileprivate var logMetadata: Logger.Metadata {
        ["method": "\(httpMethod ?? "")", "host": "\(url?.host ?? "")"]
    }
}

/// A request on its way out: the one the modifier returned, which an error status carries, and
/// the URLRequest the session sends for it.
private struct Sending: Sendable {
    let request: HTTPRequest
    let urlRequest: URLRequest
    /// The URL ``urlRequest`` is sent to.
    let sentURL: URL

    /// `request` with `body`, as the session sends it.
    ///
    /// - Throws: ``RESTServiceError/invalidRequest`` when the session can't send it.
    init(request: HTTPRequest, body: Data?) throws(RESTServiceError) {
        let urlRequest = try URLRequest(sending: request, body: body)
        // HTTPTypesFoundation's bridge makes a URLRequest only from a request with a URL, so this
        // never throws; it is checked rather than unwrapped so a bridge that changes can't trap.
        guard let sentURL = urlRequest.url else { throw .invalidRequest }
        self.request = request
        self.urlRequest = urlRequest
        self.sentURL = sentURL
    }
}

extension Sending {
    // Only an HTTP response has a status; any other URLResponse (a file: URL's, say) is no answer
    // to an HTTP request. A HEAD response has no content (RFC 9110 §9.3.2), so bytes a transport
    // delivers for one aren't its body.
    //
    // A 4xx or 5xx says the request failed (RFC 9110 §15.5, §15.6), so it is thrown, carrying
    // the request and the response; 1xx, 2xx and 3xx are answers. Classified by the code's first
    // digit, so a code HTTPTypes doesn't name throws its class's error, as RFC 9110 §15 has a
    // client treat an unrecognized code as the class's x00. A code outside 100 through 599 has no
    // class, and stays an answer.
    //
    // The URL is the response's, the last one a redirect reached, which RFC 3986 §5.1.3 makes the
    // response's base URI. Every public HTTPURLResponse initializer takes a URL, so `url` is
    // never nil here; it is optional only in Foundation's signature. The URL the request was sent
    // to stands in for it rather than a force unwrap, so a Foundation that one day gives nil
    // can't trap.
    fileprivate func answer(data: Data, urlResponse: URLResponse) throws -> RESTServiceResponse {
        guard let httpURLResponse = urlResponse as? HTTPURLResponse, let response = httpURLResponse.httpResponse else {
            throw RESTServiceError.notHTTPResponse
        }
        let url = httpURLResponse.url ?? sentURL
        let body = request.method == .head ? Data() : data
        switch response.status.kind {
        // The initializers throw only for a status outside their class, which this switch rules out.
        case .clientError: throw try HTTPClientError(request: request, response: response, data: body, url: url)
        case .serverError: throw try HTTPServerError(request: request, response: response, data: body, url: url)
        case .informational, .successful, .redirection, .invalid: return RESTServiceResponse(data: body, response: response, url: url)
        }
    }
}

extension URLError {
    // URLSession reports the cancellation of its task as URLError(.cancelled), which Afluent's
    // `retry` would retry and `handleEvents` would report as a failure; so when the task running
    // the work is cancelled, the caller gets the CancellationError cancellation means everywhere
    // else. A URLError(.cancelled) the task didn't ask for (the session was invalidated) is a
    // transport failure, carrying the request that was being sent. A session throws only
    // URLErrors, so other errors pass through.
    fileprivate func failure(sending request: HTTPRequest) -> any Error {
        code == .cancelled && Task.isCancelled ? CancellationError() : RESTServiceError.transportFailed(self, request: request)
    }
}

extension RESTServiceError {
    // The case, and a transport failure's code; the URLError's description is left out, as it
    // names the URL, query included.
    fileprivate var logMetadata: Logger.Metadata {
        switch self {
        case .transportFailed(let error, _): ["error": "transportFailed", "code": "\(error.code.rawValue)"]
        case .notHTTPResponse: ["error": "notHTTPResponse"]
        case .invalidRequest: ["error": "invalidRequest"]
        }
    }
}
