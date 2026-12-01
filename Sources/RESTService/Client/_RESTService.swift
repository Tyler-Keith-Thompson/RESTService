import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import HTTPTypesFoundation
import Logging

// The leading underscore keeps the conformer out of autocomplete, so callers reach for the
// protocol and resolve it from `Container.RESTService`.
struct _RESTService: RESTService {
    /// The base URL and default header fields this client sends its requests with.
    let configuration: RESTServiceConfiguration
    /// The transport this client sends its requests through: the configuration's, or the one
    /// resolved for it when the client was built.
    let transport: any RESTServiceTransport
    /// The logger this client's requests log to.
    let logger: Logger

    func request(
        _ url: URL,
        method: HTTPRequest.Method,
        body: Data?,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        let transport = self.transport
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
        // The transport is called inside the work, so nothing is sent until it is executed, and
        // each execution sends again. The debug record says the request was handed to the
        // transport, not that it was sent: a transport may still refuse it (`invalidRequest`)
        // without sending anything.
        return DeferredTask {
            try await requestModifier(try HTTPRequest(method: method, checking: target, headerFields: headerFields))
                .removingDefaults(headerFields)
        }
            .tryMap { request in try request.checkedForSending(body: body) }
            .flatMap { request in
                DeferredTask { try await transport.send(request, body: body) }
                    .handleEvents(receiveOperation: { logger.debug("Handing request to transport", metadata: request.logMetadata) })
                    .mapError { error in (error as? TransportFailure).map { RESTServiceError.transportFailed($0, request: request) } ?? error }
                    .tryMap { try $0.answering(request) }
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
// different configurations live side by side. A configuration (or transport) registered on a
// factory of its own was rejected: it gives one configuration per container, not per client.
// Consumers inject the client with the configuration after the factory,
// `@ConstructorInjected(Container.RESTService, configuration) var client: any RESTService`, or
// `@Injected`/`@LazyInjected` the same way. The macro evaluates the configuration as a stored
// property's initial value, so it can't read `self`; a consumer whose instances each need a
// different configuration calls `Container.RESTService(configuration)` in its init instead.
//
// The scope is unique, a new client per resolution, and must stay so while configurations compare
// a transport that is neither Hashable nor a class by its type alone: a `.cached` or `.shared`
// scope keyed by the configuration could hand one caller a client bound to another caller's
// transport of the same type.
extension Container {
    /// The default ``RESTService/RESTService``, sending its requests with the configuration it
    /// is resolved with.
    ///
    /// Each resolution builds a client with that configuration's base URL, default header
    /// fields and transport, and the logger ``RESTServiceLogger`` resolves to then; clients hold
    /// no other state. A configuration with no transport gets the one
    /// ``RESTServiceURLSessionTransport`` resolves to over `URLSession.shared`, also then. Pass
    /// `RESTServiceConfiguration()` for no base URL, no default fields and that transport:
    ///
    /// ```swift
    /// let client = Container.RESTService(RESTServiceConfiguration(transport: transport))
    /// ```
    ///
    /// Tests register a mock for every configuration with `register { _ in mock }`, or resolve
    /// the real client with `useProduction()`, a logger registered on ``RESTServiceLogger``, and
    /// a `MockRESTServiceTransport` in the configuration or registered on
    /// ``RESTServiceURLSessionTransport``.
    public static let RESTService = Factory { (configuration: RESTServiceConfiguration) in
        // The logger is injected, not the `private static let logger` the house rules give a type
        // that logs, because the owner asked that an application can send these records to the
        // logging it already uses. Resolved here, as the client is built, so a client logs to the
        // logger registered in the container that built it, however late its work runs. The
        // default transport is resolved here too, rather than built by the configuration's default
        // argument, so a test that registers a transport on its factory replaces it, and one that
        // forgets stops as unregistered rather than reaching the network.
        _RESTService(
            configuration: configuration,
            transport: configuration.transport ?? Container.RESTServiceURLSessionTransport(.shared),
            logger: Container.RESTServiceLogger()
        ) as RESTService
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

extension HTTPRequest {
    // Checks that hold whatever the transport, so no transport needs to repeat them.
    fileprivate func checkedForSending(body: Data?) throws(RESTServiceError) -> HTTPRequest {
        // RFC 9110 §9.3.6 gives CONNECT a request-target "consisting of only the host and port
        // number of the tunnel destination", and the tunnel it opens is no body a unit of work
        // could answer with, whatever sends it. So every CONNECT throws. Sending one to the path,
        // built as a GET with its method put back, was rejected: RFC 9112 §3.2.3 says a client
        // "MUST send only the host and port".
        guard method != .connect else { throw .invalidRequest }
        // RFC 9110 §9.3.8: a client MUST NOT send content in a TRACE. Content is the body's octets
        // (§6.4), so an empty body is no content, and is sent as `nil` is.
        guard method != .trace || body?.isEmpty != false else { throw .invalidRequest }
        return self
    }

    // The method and host that are sent, as `requested` metadata is for the request asked for.
    fileprivate var logMetadata: Logger.Metadata {
        ["method": "\(method.rawValue)", "host": "\(url?.host ?? "")"]
    }
}

extension RESTServiceResponse {
    // A HEAD response has no content (RFC 9110 §9.3.2), so bytes a transport delivers for one
    // aren't its body.
    //
    // A 4xx or 5xx says the request failed (RFC 9110 §15.5, §15.6), so it is thrown, carrying
    // the request and the response; 1xx, 2xx and 3xx are answers. Classified by the code's first
    // digit, so a code HTTPTypes doesn't name throws its class's error, as RFC 9110 §15 has a
    // client treat an unrecognized code as the class's x00. A code outside 100 through 599 has no
    // class, and stays an answer.
    fileprivate func answering(_ request: HTTPRequest) throws -> RESTServiceResponse {
        let body = request.method == .head ? Data() : data
        switch response.status.kind {
        // The initializers throw only for a status outside their class, which this switch rules out.
        case .clientError: throw try HTTPClientError(request: request, response: response, data: body, url: url)
        case .serverError: throw try HTTPServerError(request: request, response: response, data: body, url: url)
        case .informational, .successful, .redirection, .invalid: return RESTServiceResponse(data: body, response: response, url: url)
        }
    }
}

extension RESTServiceError {
    // The case, and a transport failure's category; never the request's path, query or fields.
    fileprivate var logMetadata: Logger.Metadata {
        switch self {
        case .transportFailed(let failure, _): ["error": "transportFailed", "failure": "\(failure)"]
        case .notHTTPResponse: ["error": "notHTTPResponse"]
        case .invalidRequest: ["error": "invalidRequest"]
        }
    }
}
