// RESTService's requests against a model of what they send and what they give back. Each input
// picks a URL built from small pieces (with and without a scheme or host, with queries, fragments,
// credentials and characters that need escaping), a method (the nine RFC 9110 names and an
// extension token), a body or none, a request modifier and the stub's answer. The work must send
// nothing before it is executed; a URL without a scheme must throw URLError(.badURL) before the
// modifier runs; a throwing modifier's error must reach the caller; a request left without a
// scheme or host after the modifier must throw URLError(.badURL); none of those sends anything.
// Otherwise exactly one request reaches the session with the method asked for (or the modifier's),
// to the host, carrying the body and the modifier's fields and path, and the response is the
// stub's status, header fields and body, whatever the status, except that a HEAD's body is empty.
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
import RESTService
import Synchronization

@main
enum FuzzRESTService {
    static func main() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        Container.urlSession.register { session }
        runFuzzer(fuzz)
    }

    static let schemes = ["https", "http", "ftp", ""]
    static let hosts = ["example.com", "localhost:8080", "", "user:pw@example.com"]
    static let pathPieces = ["/", "a", "?", "=", "&", "#", "%20", "é", " ", ".."]
    static let fieldNames = ["Content-Type", "ETag", "Retry-After", "X-Request-ID"]
    static let fieldValues = ["a", "1", "application/json", #""v1""#]
    // Literal tokens, so they are valid field names and methods; a trap here would fire on the
    // first input.
    static let fuzzField = HTTPField.Name("X-Fuzz")!
    static let methods: [HTTPRequest.Method] = [.get, .head, .post, .put, .patch, .delete, .options, .trace, .connect, HTTPRequest.Method("PURGE")!]

    enum Modifier: CaseIterable {
        case none, addField, setPath, setAuthority, removeScheme, removeAuthority, makeHead, fail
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
        let status = 100 + (input.byte() << 8 | input.byte()) % 500
        var fields: [String: String] = [:]
        for name in fieldNames where input.int(below: 2) == 1 {
            fields[name] = fieldValues[input.int(below: fieldValues.count)]
        }
        let body = Data((0 ..< input.int(in: 0 ... 16)).map { _ in UInt8(input.byte()) })
        StubProtocol.reset(answering: StubProtocol.Answer(status: status, headerFields: fields, body: body))

        let work = Container.RESTService().request(url, method: method, body: requestBody) { request in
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
            }
            return request
        }
        check(StubProtocol.received.isEmpty, "\(url) was sent before execute()")
        let outcome = execute(work)
        let received = StubProtocol.received

        // A URL without a scheme fails before the modifier runs. One with a scheme but no host
        // reaches the modifier, which may supply the host, so only the modified request decides.
        guard url.scheme != nil else {
            check(received.isEmpty, "\(url) sent \(received.count) requests")
            check((outcome.failure as? URLError)?.code == .badURL, "\(url) gave \(outcome)")
            return
        }
        guard modifier != .fail else {
            check(received.isEmpty, "\(url) sent a request after its modifier threw")
            check(outcome.failure is ModifierFailure, "\(url): the modifier's error became \(outcome)")
            return
        }
        let expectedHost = modifier == .setAuthority ? "example.org" : url.host ?? ""
        guard !expectedHost.isEmpty, modifier != .removeScheme, modifier != .removeAuthority else {
            check(received.isEmpty, "\(url) with \(modifier) sent \(received.count) requests")
            check((outcome.failure as? URLError)?.code == .badURL, "\(url) with \(modifier) gave \(outcome)")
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
        check(received[0].body == requestBody ?? Data(), "\(url): body \(Array(received[0].body)), sent \(requestBody.map(Array.init) ?? [])")
        check(request.url?.host == expectedHost, "\(url) went to \(request.url?.absoluteString ?? "no URL")")
        if modifier == .addField {
            check(request.value(forHTTPHeaderField: "X-Fuzz") == "1", "\(url): the modifier's field was not sent")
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

extension Result {
    fileprivate var failure: Failure? {
        guard case .failure(let error) = self else { return nil }
        return error
    }
}
