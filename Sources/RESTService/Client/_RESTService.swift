import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import HTTPTypesFoundation
import Logging
import OpenAPIRuntime

// The leading underscore keeps the conformer out of autocomplete, so callers reach for the
// protocol and resolve it from `Container.RESTService`.
struct _RESTService: RESTService {
    /// The base URL, default header fields and transport this client sends its requests with.
    let configuration: RESTServiceConfiguration
    /// The logger this client's requests log to.
    // Injected, not the `private static let logger` the house rules give a type that logs, because
    // the owner asked that an application can send these records to the logging it already uses.
    // Resolved as the client is built, so a client logs to the logger registered in the container
    // that built it, however late its work runs.
    @ConstructorInjected(Container.RESTServiceLogger) var logger: Logger

    func request(
        _ url: URL,
        method: HTTPRequest.Method,
        body: Data?,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        exchange(url, method: method, carryingContent: body?.isEmpty == false, requestModifier: requestModifier) { request, transport in
            try await transport.send(request, body: body).answering(request)
        }
    }

    func streamRequest<Output: Sendable>(
        _ url: URL,
        method: HTTPRequest.Method,
        body: HTTPBody?,
        requestModifier: @escaping RequestModifier,
        consumingResponse: @escaping @Sendable (RESTServiceStreamedResponse) async throws -> Output
    ) -> any AsynchronousUnitOfWork<Output> {
        // Made once per call, outside the work, so it outlives each execution: the work may be
        // executed again (a retry, a second `execute()`), and a single-pass body that an earlier
        // execution's transport read has nothing left to send.
        let claim = body.map(BodyClaim.init)
        // Content is the body's octets (RFC 9110 §6.4), so only a length known to be zero is
        // known to be none; any other body may carry some.
        let carriesContent = body.map { $0.length != .known(0) } ?? false
        return exchange(url, method: method, carryingContent: carriesContent, requestModifier: requestModifier) { request, transport in
            // Read here, in the execution, and carried by the bodies from here on: a transport may
            // read the request's body in a task of its own, which a task-local doesn't reach.
            // The response's body reports only once it is the consumer's, so an error status's
            // body, which the client reads for the error, isn't counted as a download.
            let reporter = TransferProgressReporter.current
            let streamed = try await transport.stream(request, body: claim?.bodyToSend().reportingProgress(.upload, to: reporter))
            let answered = try await streamed.readingFailures(of: request).answering(request)
            return try await consumingResponse(answered.reportingProgress(to: reporter))
        }
    }

    // The steps both spellings share, so a streamed request is built, checked, sent and logged as
    // a buffered one is: the URL resolved against the base, the default fields for its origin, the
    // modifier, the checks RFC 9110 sets for every transport, the transport failure stated with
    // the request it failed, the pacing `pacingToRateLimit()` asks for, and the records each
    // attempt logs. `send` is what differs: it sends the request it is handed through the transport
    // it is handed and gives the work's output.
    private func exchange<Output: Sendable>(
        _ url: URL,
        method: HTTPRequest.Method,
        carryingContent carriesContent: Bool,
        requestModifier: @escaping RequestModifier,
        sending send: @escaping @Sendable (HTTPRequest, any RESTServiceTransport) async throws -> Output
    ) -> any AsynchronousUnitOfWork<Output> {
        let logger = self.logger
        let transport = configuration.transport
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
        // Every request names its software, as RFC 9110 §10.1.5 asks of a user agent, whatever its
        // origin or method: a User-Agent holds no credential, so neither the origin rule above nor
        // TRACE's reaches it. A default User-Agent in `headerFields` that this request gets wins.
        // Added here, by the client, rather than by each transport, so both send it alike. It is
        // kept apart from `headerFields`, so a modifier that turns the request into a TRACE keeps it.
        let seed = headerFields.identifying(as: configuration.userAgent)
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
            try await requestModifier(try HTTPRequest(method: method, checking: target, headerFields: seed))
                .removingDefaults(headerFields)
        }
            .tryMap { request in try request.checkedForSending(carryingContent: carriesContent) }
            .flatMap { request in
                // Paced when the work runs inside `pacingToRateLimit()`, read here, as it is sent.
                DeferredTask { try await send(request, transport.pacedToRateLimit) }
                    .handleEvents(receiveOperation: { logger.debug("Handing request to transport", metadata: request.logMetadata) })
                    .mapError { error in (error as? TransportFailure).map { RESTServiceError.transportFailed($0, request: request) } ?? error }
            }
            .handleEvents(
                receiveError: { error in
                    // An error status is the server's answer, which callers often expect (a 404
                    // for a lookup) or wait out (a 429), so it is a degraded result, not a failure.
                    if let answered = error as? any HTTPError {
                        // The code the server sent, which for one outside 100 through 599 isn't
                        // the error's status (500), so the record shows what actually arrived.
                        let code = (answered.response?.status ?? answered.status).code
                        logger.notice("Request answered with an error status", metadata: requested.merging(["status": "\(code)"]) { $1 })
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
// different configuration keeps the configuration and resolves `Container.RESTService(configuration)`
// where it sends, into a local, as RESTServiceOpenAPI's transport does. Resolving it in init and
// storing the client is the hand-resolved dependency the macros exist to replace.
//
// The scope is unique, a new client per resolution: a client holds nothing but its configuration
// and logger, and a `.cached` or `.shared` scope would need a Hashable configuration, which a
// transport (a Mockable mock, a class) needn't be.
extension Container {
    /// The default ``RESTService/RESTService``, sending its requests with the configuration it
    /// is resolved with.
    ///
    /// Each resolution builds a client with that configuration's base URL, default header
    /// fields and transport, and the logger ``RESTServiceLogger`` resolves to then; clients hold
    /// no other state.
    ///
    /// ```swift
    /// let client = Container.RESTService(RESTServiceConfiguration(transport: transport))
    /// ```
    ///
    /// Tests register a mock for every configuration with `register { _ in mock }`, or resolve
    /// the real client with `useProduction()`, a logger registered on ``RESTServiceLogger``, and
    /// a `MockRESTServiceTransport` in the configuration.
    public static let RESTService = Factory { (configuration: RESTServiceConfiguration) in
        _RESTService(configuration: configuration) as RESTService
    }
}

extension HTTPRequest {
    // HTTPTypes traps on a URL without a scheme (and on Linux on one URLComponents can't read),
    // so the URL is checked here, where a caller gets an error instead. Package access, as
    // RESTServiceURLSession's background session builds its requests with it too.
    package init(method: Method, checking url: URL, headerFields: HTTPFields) throws(RESTServiceError) {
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

extension HTTPFields {
    // The fields with `userAgent` added as the User-Agent, unless they already have one or there
    // is none to add.
    fileprivate func identifying(as userAgent: UserAgent?) -> HTTPFields {
        guard let userAgent, self[.userAgent] == nil else { return self }
        var fields = self
        fields.setValue(userAgent)
        return fields
    }
}

extension URL {
    fileprivate func hasSameOrigin(as other: URL) -> Bool {
        Origin(self) == Origin(other)
    }
}

extension HTTPRequest {
    // Checks that hold whatever the transport, so no transport needs to repeat them.
    fileprivate func checkedForSending(carryingContent carriesContent: Bool) throws(RESTServiceError) -> HTTPRequest {
        // RFC 9110 §9.3.6 gives CONNECT a request-target "consisting of only the host and port
        // number of the tunnel destination", and the tunnel it opens is no body a unit of work
        // could answer with, whatever sends it. So every CONNECT throws. Sending one to the path,
        // built as a GET with its method put back, was rejected: RFC 9112 §3.2.3 says a client
        // "MUST send only the host and port".
        guard method != .connect else { throw .invalidRequest }
        try checkContent(carryingContent: carriesContent)
        try checkBearerTransportSecurity()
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
    // client treat an unrecognized code as the class's x00. A code outside 100 through 599 is
    // invalid, and §15 says a client "SHOULD process the response as if it had a 5xx (Server
    // Error) status code", so it throws as a 500 whose response keeps the code sent.
    fileprivate func answering(_ request: HTTPRequest) throws -> RESTServiceResponse {
        let body = request.method == .head ? Data() : data
        switch response.status.kind {
        // The initializers throw only for a status outside their class, which this switch rules out.
        case .clientError: throw try HTTPClientError(request: request, response: response, data: body, url: url)
        case .serverError: throw try HTTPServerError(request: request, response: response, data: body, url: url)
        case .invalid: throw try HTTPServerError(request: request, invalidStatusResponse: response, data: body, url: url)
        case .informational, .successful, .redirection: return RESTServiceResponse(data: body, response: response, url: url)
        }
    }
}

extension RESTServiceStreamedResponse {
    // A transport states a failure partway through the body as a TransportFailure, as it does one
    // before the head; the client states it with the request it failed, as the exchange does.
    fileprivate func readingFailures(of request: HTTPRequest) -> RESTServiceStreamedResponse {
        RESTServiceStreamedResponse(
            response: response,
            body: HTTPBody(StreamedBody(body, answering: request), length: body.length, iterationBehavior: body.iterationBehavior),
            url: url
        )
    }

    // As RESTServiceResponse's `answering`: a HEAD response has no content (RFC 9110 §9.3.2), a
    // 4xx or 5xx is thrown, classified by the code's first digit, and a code outside 100 through
    // 599 is thrown as a 500 (RFC 9110 §15). An error carries its body as data, read here, before
    // the consumer would have run, up to `errorBodyLimit`: a problem description is a few hundred
    // bytes, and an error status on a download can stream for as long as a success would, which
    // the error's data can't hold.
    fileprivate func answering(_ request: HTTPRequest) async throws -> RESTServiceStreamedResponse {
        switch response.status.kind {
        case .informational, .successful, .redirection:
            return request.method == .head ? RESTServiceStreamedResponse(response: response, body: HTTPBody(), url: url) : self
        // The initializers throw only for a status outside their class, which this switch rules out.
        case .clientError:
            throw try HTTPClientError(request: request, response: response, data: try await errorData(answering: request), url: url)
        case .serverError:
            throw try HTTPServerError(request: request, response: response, data: try await errorData(answering: request), url: url)
        case .invalid:
            throw try HTTPServerError(request: request, invalidStatusResponse: response, data: try await errorData(answering: request), url: url)
        }
    }

    // The body an error carries: none for a HEAD, else the first `errorBodyLimit` bytes.
    private func errorData(answering request: HTTPRequest) async throws -> Data {
        request.method == .head ? Data() : try await body.collectedPrefix(Self.errorBodyLimit)
    }

    // 1 MiB: far more than an error explanation needs, and little enough to hold in memory for
    // as long as the error is kept.
    private static let errorBodyLimit = 1_048_576

    // The response with a body that reports its download progress to `reporter`, if there is one.
    fileprivate func reportingProgress(to reporter: TransferProgressReporter?) -> RESTServiceStreamedResponse {
        guard reporter != nil else { return self }
        return RESTServiceStreamedResponse(response: response, body: body.reportingProgress(.download, to: reporter), url: url)
    }
}

extension HTTPBody {
    // Reads at most `maxLength` bytes, then stops reading, so the rest of the body is abandoned
    // when the body is released.
    fileprivate func collectedPrefix(_ maxLength: Int) async throws -> Data {
        var data = Data()
        for try await chunk in self {
            data.append(contentsOf: chunk.prefix(maxLength - data.count))
            if data.count == maxLength { break }
        }
        return data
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
