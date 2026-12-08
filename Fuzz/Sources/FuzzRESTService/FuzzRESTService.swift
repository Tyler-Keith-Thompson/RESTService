// RESTService's requests against a model of what they send and what they give back; a quarter of
// the inputs check respondToRateLimiting instead (FuzzRESTService+RespondToRateLimiting.swift),
// a quarter retryTransportFailures (FuzzRESTService+RetryTransportFailures.swift), and a quarter
// Pages over chains of Link fields (FuzzRESTService+Pages.swift). Each
// input picks a URL built from small pieces (with and without a scheme or host, with queries, fragments,
// credentials and characters that need escaping), a method (the nine RFC 9110 names and an
// extension token), a body or none, a request modifier, the stub's answer (an HTTP response, a
// plain URLResponse or a transport failure), up to two redirects before it (a 301, 302, 303, 307 or
// 308 to another path on the same origin, by a relative Location) and a configuration: a base URL or none, and default
// header fields, which only a request for the base's origin (or any, with no base)
// starts with, and never a TRACE (RFC 9110 §9.3.8). A modifier may be a chain of settings and
// removals of a header field, which is first checked step by step against a model (the fields as
// an array, starting from the defaults, where setting a name overwrites its first field and drops
// the rest and removing one drops them all), leaving each earlier request unchanged; or that chain
// followed by turning the request into a TRACE, after which every field still holding a default's
// name and value is gone.
// The work must send nothing before it is executed; a URL without a scheme must resolve against
// the base URL as RFC 3986 does (the base's scheme and host, inside its directory unless the path
// starts with a slash or climbs), and with no base throw RESTServiceError.invalidRequest
// before the modifier runs; a throwing modifier's error must reach the caller; a request left
// without a scheme or host after the modifier must throw invalidRequest, and so must a TRACE (asked
// for, or made by the modifier) with a non-empty body, while an empty body is no content and is
// sent, and every CONNECT (RFC 9110 §9.3.6 sends one to an authority alone, which URLSession
// can't), and an OPTIONS with a non-empty body and no single Content-Type naming a media type
// (§9.3.7); none of those sends anything. Otherwise one request per redirect and one more reach the
// session, each the same but for its URL, each redirect's at the path it named on the first
// request's origin, except where a redirect changes the method: a 303 makes a GET of any method
// but HEAD, and a 301 or 302 of a POST, without a body, and once a method other than GET or HEAD
// has become a GET the requests carry no content-specific field (RFC 9110 §15.4 step 5); a
// transport failure throws
// transportFailed with the TransportFailure its URLError code maps to (URLError(.cancelled) too, as
// no task is cancelled, which is `other`), and a plain
// URLResponse throws notHTTPResponse. Answered with HTTP, the first request has the method asked for
// (or the modifier's), to the host, carrying the modelled fields (and no field removed or never
// set), the modifier's path and the body asked for, and the response and body (returned for 1xx
// through 3xx, carried by HTTPClientError for 4xx and HTTPServerError for 5xx along with the
// request as sent) are the stub's status, header fields and body, except that a HEAD's body is
// empty, and the output's or the error's URL is the last request's.
// Nothing may trap, whatever the URL or method.

import Afluent
import Clocks
import DependencyInjection
import Dispatch
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import FuzzSupport
import HTTPTypes
import Logging
import RESTService
import RESTServiceURLSession
import Synchronization
import URLMacro

@main
enum FuzzRESTService {
    static func main() {
        // Registered once, on the default container the fuzzer resolves from: a registration per
        // input would grow the container's stack for the whole run. The logger discards: the
        // client logs every failure, which most inputs are, and printing them would slow the run.
        Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
        Container.RESTServiceClock.register { AnyClock(recordingClock) }
        runFuzzer(fuzz)
    }

    /// Runs one input: a quarter of them a single request, a quarter a request under
    /// `respondToRateLimiting`, a quarter one under `retryTransportFailures`, and a quarter a
    /// chain of `Pages`.
    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 4) {
        case 0: fuzzRequest(&input)
        case 1: fuzzRespondingToRateLimiting(&input)
        case 2: fuzzRetryingTransportFailures(&input)
        default: fuzzPages(&input)
        }
    }

    // One session for every input; each input builds its client with a configuration around it.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }()

    // With and without a trailing slash, and one with an empty path, so the base's last segment
    // is kept, dropped, or there is none.
    static let baseURLs: [URL?] = [nil, #URL("https://api.example.com/v1/"), #URL("https://api.example.com/v1"), #URL("http://localhost:8080")]
    static let schemes = ["https", "http", "ftp", ""]
    // The base URLs' hosts too, in other cases and with the default port written out, so an absolute
    // URL is sometimes for the base's origin.
    static let hosts = ["example.com", "localhost:8080", "", "user:pw@example.com", "API.example.com", "api.example.com:443"]
    static let pathPieces = ["/", "a", "?", "=", "&", "#", "%20", "é", " ", ".."]
    static let fieldNames = ["Content-Type", "ETag", "Retry-After", "X-Request-ID"]
    static let fieldValues = ["a", "1", "application/json", #""v1""#]
    // Literal tokens, so they are valid field names and methods; a trap here would fire on the
    // first input.
    static let fuzzField = HTTPField.Name("X-Fuzz")!
    // Case variants of one name, so a chain replaces across them, and a content-specific field,
    // which a redirect that makes a GET removes.
    static let chainNames: [HTTPField.Name] = [HTTPField.Name("X-Fuzz")!, HTTPField.Name("x-fuzz")!, HTTPField.Name("X-Fuzz-Two")!, .accept, .contentLanguage]
    // The content-specific fields RFC 9110 §15.4 step 5 lists.
    static let contentFields: Set<HTTPField.Name> = [
        .contentEncoding, .contentLanguage, .contentLocation, .contentType, .contentLength, HTTPField.Name("Digest")!, .lastModified,
    ]
    static let failureCodes: [URLError.Code] = [.timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cancelled, .unknown]

    /// The model of the URLSession transport's mapping: the codes Apple documents as no connection
    /// made are never sent, `timedOut` timed out, `networkConnectionLost` lost the connection, and
    /// every other code (`cancelled` included, when no task was cancelled) is another failure.
    static func transportFailure(for code: URLError.Code) -> TransportFailure {
        let notSent: [URLError.Code] = [
            .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .notConnectedToInternet, .dataNotAllowed,
            .internationalRoamingOff, .callIsActive,
        ]
        if notSent.contains(code) { return .notSent }
        if code == .timedOut { return .timedOut }
        if code == .networkConnectionLost { return .connectionLost }
        return .other
    }
    static let methods: [HTTPRequest.Method] = [.get, .head, .post, .put, .patch, .delete, .options, .trace, .connect, HTTPRequest.Method("PURGE")!]

    enum Modifier: CaseIterable {
        case none, addField, setPath, setAuthority, removeScheme, removeAuthority, makeHead, fail, chain, chainThenTrace
    }

    /// One change in a chain a modifier makes to the request's header fields.
    enum Step: Sendable {
        case setting(String, HTTPField.Name)
        case removing(HTTPField.Name)
    }

    struct ModifierFailure: Error {}

    static func fuzzRequest(_ input: inout FuzzInput) {
        let scheme = schemes[input.int(below: schemes.count)]
        let host = hosts[input.int(below: hosts.count)]
        let path = (0 ..< input.int(in: 0 ... 4)).map { _ in pathPieces[input.int(below: pathPieces.count)] }.joined()
        guard let url = URL(string: (scheme.isEmpty ? "" : scheme + "://") + host + path) else { return }
        let method = methods[input.int(below: methods.count)]
        let requestBody = input.int(below: 2) == 1 ? Data((0 ..< input.int(in: 0 ... 16)).map { _ in UInt8(input.byte()) }) : nil
        let modifier = Modifier.allCases[input.int(below: Modifier.allCases.count)]
        let steps: [Step] = modifier != .chain && modifier != .chainThenTrace ? [] : (0 ..< input.int(in: 0 ... 5)).map { _ in
            switch input.int(below: 3) {
            case 0: .removing(chainNames[input.int(below: chainNames.count)])
            default: .setting(fieldValues[input.int(below: fieldValues.count)], chainNames[input.int(below: chainNames.count)])
            }
        }
        let status = 100 + (input.byte() << 8 | input.byte()) % 500
        var fields: [String: String] = [:]
        for name in fieldNames where input.int(below: 2) == 1 {
            fields[name] = fieldValues[input.int(below: fieldValues.count)]
        }
        let body = Data((0 ..< input.int(in: 0 ... 16)).map { _ in UInt8(input.byte()) })
        // Half the inputs answer with HTTP, so most reach the response's checks.
        let form: StubProtocol.Form = switch input.int(below: 4) {
        case 0: .notHTTP
        case 1: .failure(failureCodes[input.int(below: failureCodes.count)])
        default: .http
        }
        let redirectStatuses = (0 ..< input.int(in: 0 ... 2)).map { _ in [301, 302, 303, 307, 308][input.int(below: 5)] }
        let baseURL = baseURLs[input.int(below: baseURLs.count)]
        // Set in turn, so a later spelling of a name replaces an earlier one, as HTTPFields does.
        var defaults = HTTPFields()
        for _ in 0 ..< input.int(in: 0 ... 3) {
            defaults[chainNames[input.int(below: chainNames.count)]] = fieldValues[input.int(below: fieldValues.count)]
        }
        let redirects = redirectStatuses.indices.map { hop in
            StubProtocol.Answer(status: redirectStatuses[hop], headerFields: [:], body: Data(), form: .redirect("/moved/\(hop + 1)"))
        }
        StubProtocol.reset(answering: redirects + [StubProtocol.Answer(status: status, headerFields: fields, body: body, form: form)])
        let expectedSent = redirectStatuses.count + 1
        // The addField modifier sets one field, so the model treats it as that step.
        let modelSteps: [Step] = modifier == .addField ? [.setting("1", fuzzField)] : steps
        let target = modelTarget(of: url, base: baseURL)
        let expectedMethod: HTTPRequest.Method = switch modifier {
        case .makeHead: .head
        case .chainThenTrace: .trace
        default: method
        }
        // A TRACE asked for starts with no defaults; one the modifier makes loses every field
        // that still has a default's name and value (each name is in `defaults` once).
        let seeded = target.sendsDefaults && method != .trace ? defaults : [:]
        let chained = checkChain(modelSteps, defaults: seeded)
        let expectedFields = expectedMethod != .trace ? chained : chained.filter { field in
            !seeded.contains { $0.name == field.name && $0.value == field.value }
        }
        // The modifier can't change the body, so the one asked for is the one sent.
        let expectedRequestBody = requestBody
        // The method and body of each request sent, the first and then each redirect's, as the
        // stub redirects them: a 303 makes a GET of any method but HEAD, and a 301 or 302 of a
        // POST, without a body; any other redirect keeps both.
        var expectedHops: [(method: HTTPRequest.Method, body: Data?)] = [(expectedMethod, expectedRequestBody)]
        for status in redirectStatuses {
            let last = expectedHops[expectedHops.count - 1]
            let makesGET = status == 303 && last.method != .head || [301, 302].contains(status) && last.method == .post
            expectedHops.append(makesGET ? (.get, nil) : last)
        }

        let client = Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, headerFields: defaults, session: session))
        let work = client.request(url, method: method, body: requestBody) { request in
            var request = request
            switch modifier {
            case .none: break
            case .addField: request.headerFields[fuzzField] = "1"
            case .setPath: request.path = "/fuzzed"
            case .setAuthority: request.authority = "example.org"
            case .removeScheme: request.scheme = nil
            case .removeAuthority: request.authority = nil
            case .makeHead: request.method = .head
            case .fail: throw ModifierFailure()
            case .chain: request = steps.reduce(request) { $0.applying($1) }
            case .chainThenTrace:
                request = steps.reduce(request) { $0.applying($1) }
                request.method = .trace
            }
            return request
        }
        check(StubProtocol.received.isEmpty, "\(url) was sent before execute()")
        let outcome = execute(work)
        let received = StubProtocol.received

        // A URL without a scheme resolves against the base URL; with no base it fails before the
        // modifier runs. One with a scheme but no host reaches the modifier, which may supply the
        // host, so only the modified request decides.
        guard url.scheme != nil || baseURL != nil else {
            check(received.isEmpty, "\(url) sent \(received.count) requests")
            check(outcome.failure as? RESTServiceError == .invalidRequest, "\(url) gave \(outcome)")
            return
        }
        guard modifier != .fail else {
            check(received.isEmpty, "\(url) sent a request after its modifier threw")
            check(outcome.failure is ModifierFailure, "\(url): the modifier's error became \(outcome)")
            return
        }
        let expectedHost = modifier == .setAuthority ? "example.org" : target.host
        guard !expectedHost.isEmpty, modifier != .removeScheme, modifier != .removeAuthority else {
            check(received.isEmpty, "\(url) with \(modifier) sent \(received.count) requests")
            check(outcome.failure as? RESTServiceError == .invalidRequest, "\(url) with \(modifier) gave \(outcome)")
            return
        }
        guard expectedMethod != .trace || (requestBody ?? Data()).isEmpty else {
            check(received.isEmpty, "\(url): a TRACE with a \(requestBody?.count ?? 0)-byte body sent \(received.count) requests")
            check(outcome.failure as? RESTServiceError == .invalidRequest, "\(url): a TRACE with a body gave \(outcome)")
            return
        }
        guard expectedMethod != .connect else {
            check(received.isEmpty, "\(url): a CONNECT sent \(received.count) requests")
            check(outcome.failure as? RESTServiceError == .invalidRequest, "\(url): a CONNECT gave \(outcome)")
            return
        }
        guard expectedMethod != .options || (requestBody ?? Data()).isEmpty || describesMediaType(expectedFields) else {
            check(received.isEmpty, "\(url): an OPTIONS with a \(requestBody?.count ?? 0)-byte body and no media type sent \(received.count) requests")
            check(outcome.failure as? RESTServiceError == .invalidRequest, "\(url): an OPTIONS with a body and no media type gave \(outcome)")
            return
        }
        switch form {
        case .http: break
        case .redirect:
            return check(false, "\(url): the last answer is never a redirect")
        case .notHTTP:
            check(received.count == expectedSent, "\(url) sent \(received.count) requests, modelled \(expectedSent)")
            check(outcome.failure as? RESTServiceError == .notHTTPResponse, "\(url) answered without HTTP gave \(outcome)")
            return
        case .failure(let code):
            check(received.count == expectedSent, "\(url) sent \(received.count) requests, modelled \(expectedSent)")
            let expectedFailure = transportFailure(for: code)
            let actual: TransportFailure? = if case .transportFailed(let failure, _) = outcome.failure as? RESTServiceError { failure } else { nil }
            check(actual == expectedFailure, "\(url) failing with \(code) gave \(outcome)")
            // The description gives the failure and the method alone, never the URL's path or query.
            let expectedDescription = "RESTServiceError.transportFailed(\(expectedFailure), \(expectedMethod.rawValue))"
            let description = outcome.failure.map { "\($0)" } ?? ""
            check(description == expectedDescription, "\(url) failing with \(code) is described as \(description)")
            return
        }
        // A 4xx or 5xx throws its class's error carrying the response and body, which are checked
        // as returned ones are, and the request as sent.
        let output: RESTServiceResponse
        switch (outcome, status) {
        case (.success(let returned), 100 ... 399):
            output = returned
        case (.failure(let error as any HTTPError), 400 ... 599):
            guard let response = error.response, let data = error.data, let sent = error.request, let answeredURL = error.url else {
                return check(false, "\(url): a \(status) error carried no response, body, request or URL")
            }
            check(error.status.code == status, "\(url): a \(status) threw \(error.status.code)")
            check((error is HTTPClientError) == (status < 500), "\(url): a \(status) threw \(type(of: error))")
            check(sent.method == expectedMethod, "\(url): the error's request is a \(sent.method), sent \(expectedMethod)")
            output = RESTServiceResponse(data: data, response: response, url: answeredURL)
        default:
            check(false, "\(url) with \(modifier) answered \(status) gave \(outcome)")
            return
        }
        let response = output.response
        guard received.count == expectedSent else {
            return check(false, "\(url) sent \(received.count) requests, modelled \(expectedSent)")
        }
        let request = received[0].request
        // Each redirect goes to the path it names on the first request's origin, and the last
        // request's URL is the one the response came from.
        let origin = writtenOrigin(of: request.url?.absoluteString ?? "")
        let expectedURLs = [request.url?.absoluteString ?? ""] + redirectStatuses.indices.map { "\(origin)/moved/\($0 + 1)" }
        let sentURLs = received.map { $0.request.url?.absoluteString ?? "" }
        check(sentURLs == expectedURLs, "\(url): redirected through \(sentURLs), modelled \(expectedURLs)")
        check(output.url.absoluteString == expectedURLs.last, "\(url): the output's URL is \(output.url), the last sent \(expectedURLs.last ?? "")")
        for (sent, hop) in zip(received, expectedHops) {
            check(sent.request.httpMethod == hop.method.rawValue, "\(url): \(hop.method) sent as \(sent.request.httpMethod ?? "no method")")
            check(sent.body == hop.body ?? Data(), "\(url): body \(Array(sent.body)), modelled \(hop.body.map(Array.init) ?? [])")
        }
        check(request.url?.host == expectedHost, "\(url) against \(baseURL?.absoluteString ?? "no base") went to \(request.url?.absoluteString ?? "no URL")")
        check(request.url?.scheme == target.scheme, "\(url) against \(baseURL?.absoluteString ?? "no base") went to \(request.url?.absoluteString ?? "no URL")")
        if modifier != .setPath {
            let path = request.url.map { $0.path(percentEncoded: true) } ?? ""
            check(path.hasPrefix(target.pathPrefix), "\(url) against \(baseURL?.absoluteString ?? "no base") went to \(path), outside \(target.pathPrefix)")
        }
        if modifier == .addField {
            check(request.value(forHTTPHeaderField: "X-Fuzz") == "1", "\(url): the modifier's field was not sent")
        }
        // A redirect on the same origin keeps every field (RFC 9110 §15.4 removes them only on
        // leaving it), but for the content-specific ones once a method other than GET or HEAD has
        // become a GET (§15.4 step 5).
        let readsOnly: Set<HTTPRequest.Method> = [.get, .head]
        for (sent, hop) in zip(received.map(\.request), expectedHops) {
            let changedToGET = readsOnly.contains(hop.method) && !readsOnly.contains(expectedMethod)
            let hopFields = changedToGET ? expectedFields.filter { !contentFields.contains($0.name) } : expectedFields
            for field in hopFields {
                let actual = sent.value(forHTTPHeaderField: field.name.rawName)
                check(actual == field.value, "\(url): \(field.name) sent as \(actual ?? "missing"), chained \(field.value)")
            }
            // Accept is left out: the session may supply one of its own.
            for name in chainNames where name != .accept && !hopFields.contains(where: { $0.name == name }) {
                let actual = sent.value(forHTTPHeaderField: name.rawName)
                check(actual == nil, "\(url): \(name) sent as \(actual ?? ""), removed or never set")
            }
        }
        if modifier == .setPath {
            check(request.url?.path == "/fuzzed", "\(url): the modifier's path became \(request.url?.path ?? "none")")
        }
        check(response.status.code == status, "status \(response.status.code), stubbed \(status)")
        let expectedBody = expectedMethod == .head ? Data() : body
        check(output.data == expectedBody, "\(expectedMethod) body \(Array(output.data)), stubbed \(Array(body))")
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            let actual = HTTPField.Name(name).flatMap { response.headerFields[$0] }
            check(actual == value, "\(name): \(actual ?? "missing"), stubbed \(value)")
        }
    }

    /// The scheme and host a request for `url` goes to, and the path it must start with, as
    /// RFC 3986 §5.2 resolves `url` against `base`.
    ///
    /// A URL with a scheme, or one with no base, is its own target. A reference starting with
    /// `//` brings its own host and takes the base's scheme. Any other reference takes the base's
    /// scheme and host, and one that neither starts with `/` nor holds `..` stays inside the base's
    /// directory (its path up to the last `/`). The default header fields go to the target when
    /// there is no base, or when the target's origin (scheme and host lowercased, the port or the
    /// scheme's default) is the base's.
    static func modelTarget(of url: URL, base: URL?) -> (scheme: String?, host: String, pathPrefix: String, sendsDefaults: Bool) {
        guard let base else { return (url.scheme, url.host ?? "", "", true) }
        guard url.scheme == nil else {
            return (url.scheme, url.host ?? "", "", origin(url.scheme, url.host, url.port) == origin(base.scheme, base.host, base.port))
        }
        let reference = url.absoluteString
        guard !reference.hasPrefix("//") else {
            return (base.scheme, url.host ?? "", "", origin(base.scheme, url.host, url.port) == origin(base.scheme, base.host, base.port))
        }
        let basePath = base.path(percentEncoded: true)
        // Without a `/` in the path (an empty one, the only kind a base with a host can have
        // without one, since RFC 3986 §3.3 starts any other with `/`), the directory is the root.
        let directory = basePath.lastIndex(of: "/").map { String(basePath[...$0]) } ?? "/"
        let staysInDirectory = !reference.hasPrefix("/") && !reference.contains("..")
        return (base.scheme, base.host ?? "", staysInDirectory ? directory : "", true)
    }

    /// Whether `fields` carry the one valid `Content-Type` RFC 9110 §9.3.7 requires of an OPTIONS
    /// with content: a single field whose value, from `fieldValues`, is the one of them that is a
    /// media type (two lines join into a value that isn't one).
    static func describesMediaType(_ fields: [HTTPField]) -> Bool {
        let contentTypes = fields.filter { $0.name == .contentType }
        return contentTypes.count == 1 && contentTypes[0].value == "application/json"
    }

    /// The scheme and authority of `url` as written: the text before the first `/`, `?` or `#`
    /// after `://`.
    static func writtenOrigin(of url: String) -> String {
        guard let separator = url.range(of: "://") else { return url }
        let end = url[separator.upperBound...].firstIndex { "/?#".contains($0) } ?? url.endIndex
        return String(url[..<end])
    }

    /// An origin as text, written out independently of the client's own comparison.
    static func origin(_ scheme: String?, _ host: String?, _ port: Int?) -> String {
        let scheme = scheme?.lowercased() ?? ""
        let defaultPort = ["http": 80, "https": 443][scheme]
        return "\(scheme)://\(host?.lowercased() ?? ""):\((port ?? defaultPort).map(String.init) ?? "")"
    }

    /// Applies `steps` to a request carrying `defaults`, checking each step against the model, and
    /// returns the fields the last request should have.
    static func checkChain(_ steps: [Step], defaults: HTTPFields) -> [HTTPField] {
        var request = HTTPRequest(method: .post, url: #URL("https://example.com/model"), headerFields: defaults)
        var expectedFields: [HTTPField] = Array(defaults)
        for step in steps {
            let before = request
            let next = request.applying(step)
            switch step {
            case .setting(let value, let name):
                if let first = expectedFields.firstIndex(where: { $0.name == name }) {
                    expectedFields = expectedFields.indices.filter { $0 == first || expectedFields[$0].name != name }.map { expectedFields[$0] }
                    expectedFields[first] = HTTPField(name: name, value: value)
                } else {
                    expectedFields.append(HTTPField(name: name, value: value))
                }
            case .removing(let name):
                expectedFields.removeAll { $0.name == name }
            }
            check(Array(next.headerFields) == expectedFields, "\(step): fields \(next.headerFields), modelled \(expectedFields)")
            check(next.method == .post && next.path == "/model", "\(step) changed the method or path")
            check(request == before, "\(step) changed the request it was called on")
            request = next
        }
        return expectedFields
    }

    /// Runs `work` to completion from the fuzzer's synchronous callback.
    static func execute(_ work: any AsynchronousUnitOfWork<RESTServiceResponse>) -> Result<RESTServiceResponse, any Error> {
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            let result: Result<RESTServiceResponse, any Error>
            do {
                result = .success(try await work.execute())
            } catch {
                result = .failure(error)
            }
            outcome.result.withLock { $0 = result }
            done.signal()
        }
        done.wait()
        // The task sets the result before it signals, and the wait returns only after the signal.
        return outcome.result.withLock { $0! }
    }

    /// Where the task running the work leaves its result for the waiting thread.
    final class Outcome: Sendable {
        let result = Mutex<Result<RESTServiceResponse, any Error>?>(nil)
    }
}

extension HTTPRequest {
    fileprivate func applying(_ step: FuzzRESTService.Step) -> HTTPRequest {
        var request = self
        switch step {
        case .setting(let value, let name): request.headerFields[name] = value
        case .removing(let name): request.headerFields[name] = nil
        }
        return request
    }
}

extension Result {
    fileprivate var failure: Failure? {
        guard case .failure(let error) = self else { return nil }
        return error
    }
}
