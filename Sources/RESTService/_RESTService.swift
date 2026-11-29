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
    ) -> any AsynchronousUnitOfWork<Output> {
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
        // Sent through Afluent's `deferredDataTask` rather than HTTPTypesFoundation's
        // `URLSession.data(for:)` and `upload(for:from:)`, which return the same pair: theirs
        // throw a private conversion error, where callers need `invalidRequest` and
        // `notHTTPResponse`, they can't send a CONNECT, and a body would go as an upload task.
        return DeferredTask {
            try await requestModifier(try HTTPRequest(method: method, checking: target, headerFields: headerFields))
                .removingDefaults(headerFields)
        }
            .tryMap { Sending(request: $0, urlRequest: try URLRequest(sending: $0, body: body)) }
            .flatMap { sending in
                urlSession.deferredDataTask(for: sending.urlRequest)
                    .handleEvents(receiveOperation: { logger.debug("Sending request", metadata: sending.urlRequest.logMetadata) })
                    .mapError { ($0 as? URLError)?.failure(sending: sending.request) ?? $0 }
                    .tryMap { try sending.request.answer(data: $0.data, urlResponse: $0.response) }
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
// Consumers resolve the client by calling the factory in their init, as DependencyInjection's
// injection macros (`@Injected`, `@ConstructorInjected`) don't support parameterized factories;
// once they do, a consumer could declare it with one.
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
    // RFC 6454 origins: scheme and host compared case-insensitively, and a missing port taken as
    // the scheme's default, so `https://api.example.com:443` is the origin of
    // `https://api.example.com`.
    fileprivate func hasSameOrigin(as other: URL) -> Bool {
        Origin(self) == Origin(other)
    }
}

private struct Origin: Equatable {
    var scheme: String?
    var host: String?
    var port: Int?

    init(_ url: URL) {
        scheme = url.scheme?.lowercased()
        host = url.host?.lowercased()
        let defaultPort: Int? = switch scheme {
        case "http": 80
        case "https": 443
        default: nil
        }
        port = url.port ?? defaultPort
    }
}

extension URLRequest {
    // A request modifier may remove the scheme, authority or path, which leaves no URL to send to,
    // or supply the authority a URL like `https:///users` lacked. HTTPTypes gives an OPTIONS
    // request for `*` no URL either, and URLSession has no way to send one.
    fileprivate init(sending request: HTTPRequest, body: Data?) throws(RESTServiceError) {
        // HTTPTypesFoundation turns an extended CONNECT for "websocket" into a GET to a ws: or
        // wss: URL, which would send a method other than the one asked for, and a data task can't
        // carry any extended CONNECT's stream; so every one throws rather than being rewritten.
        guard request.extendedConnectProtocol == nil else { throw .invalidRequest }
        // An empty authority (`https:///users`) names no host. Apple's URLRequest bridge refuses
        // it, but on Linux it builds a URL that a session would try to send.
        guard request.authority?.isEmpty != true else { throw .invalidRequest }
        // RFC 9110 §9.3.8: a client MUST NOT send content in a TRACE. Content is the body's octets
        // (§6.4), so an empty body is no content, and URLSession sends it as it sends `nil`.
        guard request.method != .trace || body?.isEmpty != false else { throw .invalidRequest }
        guard var urlRequest = URLRequest(httpRequest: request) ?? URLRequest(connecting: request) else {
            throw .invalidRequest
        }
        urlRequest.httpBody = body
        self = urlRequest
    }

    // The method and host that are sent, as `requested` metadata is for the request asked for.
    fileprivate var logMetadata: Logger.Metadata {
        ["method": "\(httpMethod ?? "")", "host": "\(url?.host ?? "")"]
    }

    // HTTPTypes gives a CONNECT request no URL, since RFC 9110 sends it to an authority alone,
    // which URLSession can't do: on Apple platforms and Linux it sends any method to the URL's
    // path. So a CONNECT is built as a GET would be, then given its method back, and the server
    // sees CONNECT to the path. Throwing for CONNECT was rejected: a server that answers a CONNECT
    // to a path gets one, and the method's limits are documented on `connect`.
    fileprivate init?(connecting request: HTTPRequest) {
        guard request.method == .connect else { return nil }
        var addressed = request
        addressed.method = .get
        guard var urlRequest = URLRequest(httpRequest: addressed) else { return nil }
        urlRequest.httpMethod = request.method.rawValue
        self = urlRequest
    }
}

/// A request on its way out: the one the modifier returned, which an error status carries, and
/// the URLRequest the session sends for it.
private struct Sending: Sendable {
    let request: HTTPRequest
    let urlRequest: URLRequest
}

extension HTTPRequest {
    // Only an HTTP response has a status; any other URLResponse (a file: URL's, say) is no answer
    // to an HTTP request. A HEAD response has no content (RFC 9110 §9.3.2), so bytes a transport
    // delivers for one aren't its body.
    //
    // A 4xx or 5xx says the request failed (RFC 9110 §15.5, §15.6), so it is thrown, carrying
    // this request and the response; 1xx, 2xx and 3xx are answers. Classified by the code's first
    // digit, so a code HTTPTypes doesn't name throws its class's error, as RFC 9110 §15 has a
    // client treat an unrecognized code as the class's x00. A code outside 100 through 599 has no
    // class, and stays an answer.
    //
    // The URL a redirect ended at (`urlResponse.url`) isn't carried: the output is the body and
    // the response. `Location` and `Link` take their base URL as their context instead, and say
    // that after a redirect it ought to be this one (RFC 3986 §5.1.3), which callers can't read
    // from the output yet.
    fileprivate func answer(data: Data, urlResponse: URLResponse) throws -> RESTService.Output {
        guard let response = (urlResponse as? HTTPURLResponse)?.httpResponse else {
            throw RESTServiceError.notHTTPResponse
        }
        let body = method == .head ? Data() : data
        switch response.status.kind {
        // The initializers throw only for a status outside their class, which this switch rules out.
        case .clientError: throw try HTTPClientError(request: self, response: response, data: body)
        case .serverError: throw try HTTPServerError(request: self, response: response, data: body)
        case .informational, .successful, .redirection, .invalid: return (data: body, response: response)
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
