// RESTService's requests against a model of what they send and what they give back. Each input
// picks a URL built from small pieces (with and without a scheme or host, with queries, fragments,
// credentials and characters that need escaping), a method (the nine RFC 9110 names and an
// extension token), a body or none, a request modifier, the stub's answer (an HTTP response, a
// plain URLResponse or a transport failure) and a configuration: a base URL or none, and default
// header fields, which only a request for the base's origin (or any, with no base)
// starts with. A modifier may be a chain of Request's addingValue and addingData and removals of
// a field, which is first checked step by step against a model (the fields as an array, starting
// from the defaults, where setting a name overwrites its first field and drops the rest and
// removing one drops them all, the body as an optional), leaving each earlier request unchanged.
// The work must send nothing before it is executed; a URL without a scheme must resolve against
// the base URL as RFC 3986 does (the base's scheme and host, inside its directory unless the path
// starts with a slash or climbs), and with no base throw RESTServiceError.invalidRequest
// before the modifier runs; a throwing modifier's error must reach the caller; a request left
// without a scheme or host after the modifier must throw invalidRequest; none of those sends
// anything. Otherwise exactly one request reaches the session; a transport failure throws
// transportFailed with its code (URLError(.cancelled) too, as no task is cancelled), and a plain
// URLResponse throws notHTTPResponse. Answered with HTTP, the request has the method asked for
// (or the modifier's), to the host, carrying the modelled fields (and no field removed or never
// set) and the modifier's path and body (the chain's last data, else the body asked for), and the
// response is the stub's status, header fields and body, whatever the status, except that a
// HEAD's body is empty.
// Nothing may trap, whatever the URL or method.

import Afluent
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
import Synchronization

@main
enum FuzzRESTService {
    static func main() {
        // The client logs every failure, which most inputs are; printing them would slow the run.
        LoggingSystem.bootstrap { _ in SwiftLogNoOpLogHandler() }
        runFuzzer(fuzz)
    }

    // One session for every input; each input builds its client with a configuration around it.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }()

    // With and without a trailing slash, and one with an empty path, so the base's last segment
    // is kept, dropped, or there is none.
    static let baseURLs: [URL?] = [nil, URL(string: "https://api.example.com/v1/"), URL(string: "https://api.example.com/v1"), URL(string: "http://localhost:8080")]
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
    // Case variants of one name, so a chain replaces across them.
    static let chainNames: [HTTPField.Name] = [HTTPField.Name("X-Fuzz")!, HTTPField.Name("x-fuzz")!, HTTPField.Name("X-Fuzz-Two")!, .accept]
    static let failureCodes: [URLError.Code] = [.timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cancelled, .unknown]
    static let methods: [HTTPRequest.Method] = [.get, .head, .post, .put, .patch, .delete, .options, .trace, .connect, HTTPRequest.Method("PURGE")!]

    enum Modifier: CaseIterable {
        case none, addField, setPath, setAuthority, removeScheme, removeAuthority, makeHead, fail, chain
    }

    /// One call in a chain of Request's modifiers.
    enum Step: Sendable {
        case addingValue(String, HTTPField.Name)
        case addingData(Data)
        case removing(HTTPField.Name)
    }

    struct ModifierFailure: Error {}

    static func fuzz(_ input: inout FuzzInput) {
        let scheme = schemes[input.int(below: schemes.count)]
        let host = hosts[input.int(below: hosts.count)]
        let path = (0 ..< input.int(in: 0 ... 4)).map { _ in pathPieces[input.int(below: pathPieces.count)] }.joined()
        guard let url = URL(string: (scheme.isEmpty ? "" : scheme + "://") + host + path) else { return }
        let method = methods[input.int(below: methods.count)]
        let requestBody = input.int(below: 2) == 1 ? Data((0 ..< input.int(in: 0 ... 16)).map { _ in UInt8(input.byte()) }) : nil
        let modifier = Modifier.allCases[input.int(below: Modifier.allCases.count)]
        let steps: [Step] = modifier != .chain ? [] : (0 ..< input.int(in: 0 ... 5)).map { _ in
            switch input.int(below: 4) {
            case 0: .addingData(Data((0 ..< input.int(in: 0 ... 8)).map { _ in UInt8(input.byte()) }))
            case 1: .removing(chainNames[input.int(below: chainNames.count)])
            default: .addingValue(fieldValues[input.int(below: fieldValues.count)], chainNames[input.int(below: chainNames.count)])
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
        let baseURL = baseURLs[input.int(below: baseURLs.count)]
        // Set in turn, so a later spelling of a name replaces an earlier one, as HTTPFields does.
        var defaults = HTTPFields()
        for _ in 0 ..< input.int(in: 0 ... 3) {
            defaults[chainNames[input.int(below: chainNames.count)]] = fieldValues[input.int(below: fieldValues.count)]
        }
        StubProtocol.reset(answering: StubProtocol.Answer(status: status, headerFields: fields, body: body, form: form))
        // The addField modifier sets one field as addingValue does, so the model treats it as that step.
        let modelSteps: [Step] = modifier == .addField ? [.addingValue("1", fuzzField)] : steps
        let target = modelTarget(of: url, base: baseURL)
        let (expectedFields, expectedRequestBody) = checkChain(modelSteps, defaults: target.sendsDefaults ? defaults : [:], body: requestBody)

        let client = Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, headerFields: defaults, session: session))
        let work = client.request(url, method: method, body: requestBody) { request in
            var request = request
            switch modifier {
            case .none: break
            case .addField: request.httpRequest.headerFields[fuzzField] = "1"
            case .setPath: request.httpRequest.path = "/fuzzed"
            case .setAuthority: request.httpRequest.authority = "example.org"
            case .removeScheme: request.httpRequest.scheme = nil
            case .removeAuthority: request.httpRequest.authority = nil
            case .makeHead: request.httpRequest.method = .head
            case .fail: throw ModifierFailure()
            case .chain: request = steps.reduce(request) { $0.applying($1) }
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
        switch form {
        case .http: break
        case .notHTTP:
            check(received.count == 1, "\(url) sent \(received.count) requests")
            check(outcome.failure as? RESTServiceError == .notHTTPResponse, "\(url) answered without HTTP gave \(outcome)")
            return
        case .failure(let code):
            check(received.count == 1, "\(url) sent \(received.count) requests")
            let actual: URLError.Code? = if case .transportFailed(let error) = outcome.failure as? RESTServiceError { error.code } else { nil }
            check(actual == code, "\(url) failing with \(code) gave \(outcome)")
            return
        }
        guard case .success(let response) = outcome else {
            check(false, "\(url) with \(modifier) failed: \(outcome)")
            return
        }
        check(received.count == 1, "\(url) sent \(received.count) requests")
        let request = received[0].request
        let expectedMethod = modifier == .makeHead ? HTTPRequest.Method.head : method
        check(request.httpMethod == expectedMethod.rawValue, "\(url): \(expectedMethod) sent as \(request.httpMethod ?? "no method")")
        check(received[0].body == expectedRequestBody ?? Data(), "\(url): body \(Array(received[0].body)), sent \(expectedRequestBody.map(Array.init) ?? [])")
        check(request.url?.host == expectedHost, "\(url) against \(baseURL?.absoluteString ?? "no base") went to \(request.url?.absoluteString ?? "no URL")")
        check(request.url?.scheme == target.scheme, "\(url) against \(baseURL?.absoluteString ?? "no base") went to \(request.url?.absoluteString ?? "no URL")")
        if modifier != .setPath {
            let path = request.url.map { $0.path(percentEncoded: true) } ?? ""
            check(path.hasPrefix(target.pathPrefix), "\(url) against \(baseURL?.absoluteString ?? "no base") went to \(path), outside \(target.pathPrefix)")
        }
        if modifier == .addField {
            check(request.value(forHTTPHeaderField: "X-Fuzz") == "1", "\(url): the modifier's field was not sent")
        }
        for field in expectedFields {
            let actual = request.value(forHTTPHeaderField: field.name.rawName)
            check(actual == field.value, "\(url): \(field.name) sent as \(actual ?? "missing"), chained \(field.value)")
        }
        // Accept is left out: the session may supply one of its own.
        for name in chainNames where name != .accept && !expectedFields.contains(where: { $0.name == name }) {
            let actual = request.value(forHTTPHeaderField: name.rawName)
            check(actual == nil, "\(url): \(name) sent as \(actual ?? ""), removed or never set")
        }
        if modifier == .setPath {
            check(request.url?.path == "/fuzzed", "\(url): the modifier's path became \(request.url?.path ?? "none")")
        }
        check(response.httpResponse.status.code == status, "status \(response.httpResponse.status.code), stubbed \(status)")
        let expectedBody = expectedMethod == .head ? Data() : body
        check(response.body == expectedBody, "\(expectedMethod) body \(Array(response.body)), stubbed \(Array(body))")
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            let actual = HTTPField.Name(name).flatMap { response.httpResponse.headerFields[$0] }
            check(actual == value, "\(name): \(actual ?? "missing"), stubbed \(value)")
        }

        var copy = response
        copy.body.append(0)
        check(response.body == expectedBody, "changing a copy changed the response")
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

    /// An origin as text, written out independently of the client's own comparison.
    static func origin(_ scheme: String?, _ host: String?, _ port: Int?) -> String {
        let scheme = scheme?.lowercased() ?? ""
        let defaultPort = ["http": 80, "https": 443][scheme]
        return "\(scheme)://\(host?.lowercased() ?? ""):\((port ?? defaultPort).map(String.init) ?? "")"
    }

    /// Applies `steps` to a request carrying `defaults` and `body`, checking each step against the
    /// model, and returns the fields and body the last request should have.
    static func checkChain(_ steps: [Step], defaults: HTTPFields, body: Data?) -> (fields: [HTTPField], body: Data?) {
        // A literal URL, so the request always builds; a trap here would fire on the first input.
        var request = Request(body: body, httpRequest: HTTPRequest(method: .post, url: URL(string: "https://example.com/model")!, headerFields: defaults))
        var expectedFields: [HTTPField] = Array(defaults)
        var expectedBody = body
        for step in steps {
            let before = request
            let next = request.applying(step)
            switch step {
            case .addingValue(let value, let name):
                if let first = expectedFields.firstIndex(where: { $0.name == name }) {
                    expectedFields = expectedFields.indices.filter { $0 == first || expectedFields[$0].name != name }.map { expectedFields[$0] }
                    expectedFields[first] = HTTPField(name: name, value: value)
                } else {
                    expectedFields.append(HTTPField(name: name, value: value))
                }
            case .addingData(let data):
                expectedBody = data
            case .removing(let name):
                expectedFields.removeAll { $0.name == name }
            }
            check(Array(next.httpRequest.headerFields) == expectedFields, "\(step): fields \(next.httpRequest.headerFields), modelled \(expectedFields)")
            check(next.body == expectedBody, "\(step): body \(next.body.map(Array.init) ?? []), modelled \(expectedBody.map(Array.init) ?? [])")
            check(next.httpRequest.method == .post && next.httpRequest.path == "/model", "\(step) changed the method or path")
            check(request == before, "\(step) changed the request it was called on")
            request = next
        }
        return (expectedFields, expectedBody)
    }

    /// Runs `work` to completion from the fuzzer's synchronous callback.
    static func execute(_ work: any AsynchronousUnitOfWork<Response>) -> Result<Response, any Error> {
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            let result: Result<Response, any Error>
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
        let result = Mutex<Result<Response, any Error>?>(nil)
    }
}

extension Request {
    fileprivate func applying(_ step: FuzzRESTService.Step) -> Request {
        switch step {
        case .addingValue(let value, let name): return addingValue(value, forHTTPHeaderField: name)
        case .addingData(let data): return addingData(data)
        case .removing(let name):
            var request = self
            request.httpRequest.headerFields[name] = nil
            return request
        }
    }
}

extension Result {
    fileprivate var failure: Failure? {
        guard case .failure(let error) = self else { return nil }
        return error
    }
}
