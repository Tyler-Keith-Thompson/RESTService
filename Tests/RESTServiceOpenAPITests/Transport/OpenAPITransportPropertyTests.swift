// Property test against a naive reference: for any server URL path (with or without a trailing
// slash) and any operation path (empty segments included, so one may start with `//`) and query
// (none, empty, or holding `?` and `/`), the URL the transport receives is the text of the
// server URL with one trailing slash dropped, then the path, then the query, as OpenAPI 3.1
// §4.8.8 appends a path to the server URL, less the dot segments RFC 3986 §5.2.2 removes.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import DependencyInjection
import Foundation
import Generators
import HTTPTypes
import Logging
import Mockable
import PropertyBased
import RESTService
import RESTServiceOpenAPI
import RESTServiceTestSupport
import Sampling
import Synchronization
import Testing

@Suite("RESTServiceOpenAPI: the transport, properties", .timeLimit(.minutes(1)))
struct OpenAPITransportPropertyTests {
    @Test("The URL sent is the server URL's text, less one trailing slash, followed by the path and query, less its dot segments", .tags(.randomized))
    func urlMatchesConcatenation() async throws {
        let alphabet = Array("abcxyz019-._~")
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                func segment(minimumLength: Int = 1) -> String {
                    String((0 ..< generator.integer(in: minimumLength ... 6)).map { _ in alphabet[generator.integer(in: 0 ..< alphabet.count)] })
                }
                let serverPath = (0 ..< generator.integer(in: 0 ... 3)).map { _ in "/" + segment() }.joined()
                let serverText = "https://api.example.com" + serverPath + (generator.bernoulli(0.5) ? "/" : "")
                // Segments may be empty, as a path parameter rendered empty makes them, so a path
                // may start with `//`.
                let path = (0 ..< generator.integer(in: 1 ... 4)).map { _ in "/" + segment(minimumLength: 0) }.joined()
                // No query, an empty one, a pair, or a pair followed by a `?` and a `/`, which a
                // query may hold (RFC 3986 §3.4).
                let query = switch generator.integer(in: 0 ... 3) {
                case 0: ""
                case 1: "?"
                case 2: "?" + segment() + "=" + segment()
                default: "?" + segment() + "=" + segment() + "?" + segment() + "/" + segment(minimumLength: 0)
                }
                // The reference, written out by hand rather than shared with the code. A `.` or
                // `..` segment, which the alphabet can spell, is removed from the joined path, as
                // RFC 3986 §5.2.2 removes dot segments from every reference. The server URL less
                // its one trailing slash is the host and serverPath, whose segments are never empty.
                let joinedPath = serverPath + path
                let expectedText = "https://api.example.com" + Self.removeDotSegments(joinedPath) + query
                guard let serverURL = URL(string: serverText), let expected = URL(string: expectedText) else {
                    Issue.record("The case's URLs don't parse: \(serverText), \(expectedText)")
                    return
                }
                let sent = Mutex<URL?>(nil)
                let transport = MockRESTServiceTransport()
                given(transport)
                    .stream(.any, body: .any)
                    .willProduce { request, _ in
                        sent.withLock { $0 = request.url }
                        return RESTServiceStreamedResponse(response: HTTPResponse(status: .noContent), body: HTTPBody(), url: expected)
                    }
                let sut = RESTServiceConfiguration(transport: transport).openAPITransport

                _ = try? await sut.send(HTTPRequest(method: .get, scheme: nil, authority: nil, path: path + query), body: nil, baseURL: serverURL, operationID: "case")

                #expect(sent.withLock { $0 } == expected)
            }
        }
    }

    /// RFC 3986 §5.2.4's remove_dot_segments, step by step.
    static func removeDotSegments(_ path: String) -> String {
        var input = Substring(path)
        var output = ""
        func removeLastSegment() {
            output = output.lastIndex(of: "/").map { String(output[..<$0]) } ?? ""
        }
        while !input.isEmpty {
            if input.hasPrefix("../") {
                input = input.dropFirst(3)
            } else if input.hasPrefix("./") {
                input = input.dropFirst(2)
            } else if input.hasPrefix("/./") {
                input = input.dropFirst(2)
            } else if input == "/." {
                input = "/"
            } else if input.hasPrefix("/../") {
                input = input.dropFirst(3)
                removeLastSegment()
            } else if input == "/.." {
                input = "/"
                removeLastSegment()
            } else if input == "." || input == ".." {
                input = ""
            } else {
                let searchStart = input.first == "/" ? input.index(after: input.startIndex) : input.startIndex
                let end = input[searchStart...].firstIndex(of: "/") ?? input.endIndex
                output += input[..<end]
                input = input[end...]
            }
        }
        return output
    }
}
