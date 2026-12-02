// The OpenAPI transport's URL against a naive reference, the one RESTServiceOpenAPITests'
// property test states: each input builds a server URL (an https origin, a path of zero to three
// segments, some empty or percent-encoded, a trailing slash or none, and a query or none) and an
// operation's request target strung from pieces (slashes, so `//` anywhere, the start included;
// characters RFC 3986 allows in a path or query and ones it doesn't, `?` and `#`, and good and bad
// percent-encodings), and sends a GET through `openAPITransport` over a transport that records the
// URL it is handed.
//
// The reference reads the target plainly: split at its first `?` into a path and a query; the path
// may hold only pchar and `/`, and the query pchar, `/` and `?` (RFC 3986 §3.3, §3.4), with every
// `%` starting two hex digits; and the server URL's text, less its query and one trailing slash,
// followed by the path, must leave a path that starts with `/` or is empty, as a URL with an
// authority needs (§3.3). When all of that holds, the URL sent is exactly that text, with `/`
// for an empty path as the client sends one (RFC 9112 §3.2.1), followed by `?` and the query, if
// the target had one, as OpenAPI 3.1 §4.8.8 appends a path to the server
// URL; otherwise the send throws RESTServiceError.invalidRequest and the transport is handed
// nothing. Nothing may trap.

import DependencyInjection
import Dispatch
import Foundation
import FuzzSupport
import HTTPTypes
import HTTPTypesFoundation
import Logging
import OpenAPIRuntime
import RESTService
import RESTServiceOpenAPI
import Synchronization

@main
enum FuzzRESTServiceOpenAPI {
    static func main() {
        // Registered once, on the default container the fuzzer resolves from: a registration per
        // input would grow the container's stack for the whole run. The logger discards, so the
        // client's records don't slow the run.
        Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
        runFuzzer(fuzz)
    }

    /// What the send did, or what the reference says it should.
    enum Outcome: Equatable {
        /// The transport was handed this URL, as text, and nothing was thrown.
        case sent(String)
        /// The send threw `invalidRequest` and handed the transport nothing.
        case invalidRequest
        /// Anything else: another error, or more than one request.
        case other(String)
    }

    // Server path segments: none needs escaping, so the server URL's text parses as written.
    static let serverSegments = ["v1", "a", "", "%20", "~", "-", ".", "..", ":", "@", "!", "="]
    static let serverQueries = ["", "?", "?x=1", "?a&b"]
    // Pieces of a request target: what RFC 3986 allows in a path or a query, and some it doesn't.
    static let targetPieces = [
        "/", "/", "/", "a", "b", "", "?", "=", "&", "%20", "%2F", "%2f", "%7e", "~", "-", ".", "..", ":", "@", "!", "$", "'", "(", ")",
        "*", "+", ",", ";", "_", " ", "#", "%", "%zz", "%4", "[", "]", "é", "\\", "^", "|", "{", "\"",
    ]

    static func fuzz(_ input: inout FuzzInput) {
        let serverPath = (0 ..< input.int(in: 0 ... 3)).map { _ in "/" + serverSegments[input.int(below: serverSegments.count)] }.joined()
        let trailingSlash = input.int(below: 2) == 0
        let serverQuery = serverQueries[input.int(below: serverQueries.count)]
        let serverText = "https://api.example.com" + serverPath + (trailingSlash ? "/" : "")
        let leadingSlash = input.int(below: 4) != 0
        let written = (leadingSlash ? "/" : "") + (0 ..< input.int(in: 0 ... 8)).map { _ in targetPieces[input.int(below: targetPieces.count)] }.joined()
        // The path as the request holds it: HTTPTypes trims a field value's leading and trailing
        // spaces and tabs, its `:path` pseudo-header field's included.
        let request = HTTPRequest(method: .get, scheme: nil, authority: nil, path: written)
        let target = request.path ?? ""

        guard let serverURL = URL(string: serverText + serverQuery) else {
            check(false, "the server URL \(serverText + serverQuery) doesn't parse")
            return
        }
        let expected = reference(serverText: serverText, target: target)
        let actual = send(request, under: serverURL)

        check(actual == expected, "server \(serverText + serverQuery), target \(written.debugDescription): sent \(actual), the reference says \(expected)")
    }

    /// The reference: the URL text a target is sent to under a server URL, given as its text
    /// without its query.
    static func reference(serverText: String, target: String) -> Outcome {
        let path: Substring
        let query: Substring?
        if let questionMark = target.firstIndex(of: "?") {
            path = target[..<questionMark]
            query = target[target.index(after: questionMark)...]
        } else {
            path = target[...]
            query = nil
        }
        guard isValid(path, allowing: "/"), isValid(query ?? "", allowing: "/?") else { return .invalidRequest }
        let joined = (serverText.hasSuffix("/") ? String(serverText.dropLast()) : serverText) + path
        let joinedPath = joined.dropFirst("https://api.example.com".count)
        guard joinedPath.isEmpty || joinedPath.hasPrefix("/") else { return .invalidRequest }
        // The client sends an empty path as `/` (RFC 9112 §3.2.1).
        return .sent(joined + (joinedPath.isEmpty ? "/" : "") + (query.map { "?" + $0 } ?? ""))
    }

    /// Whether every character of `text` is a pchar (RFC 3986 §3.3) or one of `extra`, each `%`
    /// starting two hex digits.
    static func isValid(_ text: Substring, allowing extra: String) -> Bool {
        let unreserved = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        let subDelimiters = "!$&'()*+,;="
        let hexDigits = "0123456789ABCDEFabcdef"
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "%" {
                guard index + 2 < characters.count,
                      hexDigits.contains(characters[index + 1]),
                      hexDigits.contains(characters[index + 2]) else { return false }
                index += 3
                continue
            }
            guard unreserved.contains(character) || subDelimiters.contains(character) || ":@".contains(character) || extra.contains(character) else {
                return false
            }
            index += 1
        }
        return true
    }

    /// Sends `request` under `serverURL` through `openAPITransport`, over a transport
    /// that records what it is handed, from the fuzzer's synchronous callback.
    static func send(_ request: HTTPRequest, under serverURL: URL) -> Outcome {
        let transport = RecordingTransport()
        let sut = RESTServiceConfiguration(transport: transport).openAPITransport
        let outcome = Box()
        let done = DispatchSemaphore(value: 0)
        Task {
            let result: Outcome
            do {
                _ = try await sut.send(request, body: nil, baseURL: serverURL, operationID: "fuzz")
                let urls = transport.urls.withLock { $0 }
                result = urls.count == 1 ? .sent(urls[0].absoluteString) : .other("handed \(urls)")
            } catch RESTServiceError.invalidRequest where transport.urls.withLock({ $0.isEmpty }) {
                result = .invalidRequest
            } catch {
                result = .other("\(error), handed \(transport.urls.withLock { $0 })")
            }
            outcome.result.withLock { $0 = result }
            done.signal()
        }
        done.wait()
        // The task sets the outcome before it signals, and the wait returns only after the signal.
        return outcome.result.withLock { $0! }
    }

    /// Where the task running the send leaves its outcome.
    final class Box: Sendable {
        let result = Mutex<Outcome?>(nil)
    }

    /// A transport that records the URL of every request it is handed and answers 204 No Content.
    final class RecordingTransport: RESTServiceTransport {
        let urls = Mutex<[URL]>([])

        func send(_ request: HTTPRequest, body: Data?) async throws -> RESTServiceResponse {
            let url = try record(request)
            return RESTServiceResponse(data: Data(), response: HTTPResponse(status: .noContent), url: url)
        }

        func stream(_ request: HTTPRequest, body: HTTPBody?) async throws -> RESTServiceStreamedResponse {
            let url = try record(request)
            return RESTServiceStreamedResponse(response: HTTPResponse(status: .noContent), body: HTTPBody(), url: url)
        }

        private func record(_ request: HTTPRequest) throws -> URL {
            guard let url = request.url else { throw RESTServiceError.invalidRequest }
            urls.withLock { $0.append(url) }
            return url
        }
    }
}
