// Property tests against a naive reference: the request the stub sees is the method and body
// asked for, and whatever the stub answers is the response, field for field, except that a HEAD
// response has no body; and the header fields sent are the configured ones (none for another
// origin than the base URL's) changed by the modifier's, as a dictionary keyed by lowercased name
// models them.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Generators
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Sampling
import Testing
import URLMacro

@Suite("RESTService: properties", .timeLimit(.minutes(1)))
struct RESTServicePropertyTests {
    @Test("A request sends its method and body, and its response (returned, or carried by an error status) is the stub's status, header fields and body, whatever they are", .tags(.randomized))
    func requestRoundTrip() async throws {
        // Distinct names, so the session never merges two fields into one; values a header field
        // holds unchanged (no surrounding whitespace).
        let names: [HTTPField.Name] = [.contentType, .eTag, .cacheControl, .lastModified, try #require(HTTPField.Name("X-Request-ID"))]
        // GET is drawn without a body. The stub receives a GET body (the fuzzer sends them), but
        // a real socket refuses one, so this check keeps to requests a server could see. TRACE is
        // too, as a TRACE with content throws (RESTServiceTraceTests), and so is OPTIONS, whose
        // content needs a Content-Type this request doesn't send (RESTServiceOptionsTests).
        let methods: [HTTPRequest.Method] = [
            .get, .head, .post, .put, .patch, .delete, .options, .trace, try #require(HTTPRequest.Method("PURGE")),
        ]
        let letterOrNumber: [Character] = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            let url = #URL("https://example.com/users")
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 200, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                func bytes() -> Data {
                    Data((0 ..< generator.integer(in: 0 ... 64)).map { _ in UInt8(generator.integer(in: 0 ... 255)) })
                }
                let method = methods[generator.integer(in: 0 ..< methods.count)]
                // Three in four requests have a body.
                let drawnRequestBody = generator.bernoulli(0.75) ? bytes() : nil
                let status = generator.integer(in: 100 ... 599)
                let body = bytes()
                let values = names.map { _ in
                    String((0 ..< generator.integer(in: 1 ... 12)).map { _ in letterOrNumber[generator.integer(in: 0 ..< letterOrNumber.count)] })
                }
                let present = names.map { _ in generator.bernoulli(0.5) }
                let requestBody = method == .get || method == .trace || method == .options ? nil : drawnRequestBody
                var fields = HTTPFields()
                for index in names.indices where present[index] {
                    fields[names[index]] = values[index]
                }
                let expectedData = method == .head ? Data() : body
                let expectedResponse = HTTPResponse(status: .init(code: status), headerFields: fields)
                let expectedMethods: [HTTPRequest.Method] = [method]
                let expectedBodies: [Data] = [requestBody ?? Data()]
                let session = URLSession.stubbed(
                    NetworkStub(url, method: method, respond: StubbedResponse(status: .init(code: status), headerFields: fields, body: body))
                )
                Container.RESTServiceURLSessionTransport.useProduction()
                let configuration = RESTServiceConfiguration(session: session)
                let sut = Container.RESTService(configuration)

                // A 4xx or 5xx arrives in its class's error, carrying the response, its body and URL.
                let actualData: Data?
                let actualResponse: HTTPResponse?
                let actualURL: URL?
                do {
                    let output = try await sut.request(url, method: method, body: requestBody).execute()
                    (actualData, actualResponse, actualURL) = (output.data, output.response, output.url)
                } catch let error as any HTTPError {
                    (actualData, actualResponse, actualURL) = (error.data, error.response, error.url)
                }

                #expect(actualData == expectedData)
                #expect(actualResponse == expectedResponse)
                #expect(actualURL == url)
                #expect(session.receivedRequests.map(\.method) == expectedMethods)
                #expect(session.receivedBodies == expectedBodies)
            }
        }
    }

    @Test("The header fields sent are the configured ones (none for another origin than the base URL's), with each field the modifier sets or removes changed, whatever they are", .tags(.randomized))
    func defaultHeaderFieldsSeedTheRequest() async throws {
        // Two spellings of one name, so a modifier's field replaces a default whatever its case.
        let names: [HTTPField.Name] = [
            try #require(HTTPField.Name("X-One")), try #require(HTTPField.Name("x-one")), try #require(HTTPField.Name("X-Two")), .accept,
        ]
        let modelKeys: [String] = ["accept", "x-one", "x-two"]
        let letterOrNumber: [Character] = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let url = #URL("https://example.com/users")
        // Each the base URL, the URL asked for, and whether the request is for the base's origin;
        // every one sends to `url`.
        let targets: [(baseURL: URL?, requested: URL, sameOrigin: Bool)] = [
            (nil, url, true),
            (#URL("https://example.com/"), #URL("users"), true),
            (#URL("https://EXAMPLE.com:443/v1/"), url, true),
            (#URL("https://api.example.org/"), url, false),
            (#URL("http://example.com/"), #URL("https://example.com/users"), false),
        ]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 200, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                // Three in four values are present.
                func value() -> String? {
                    guard generator.bernoulli(0.75) else { return nil }
                    return String((0 ..< generator.integer(in: 1 ... 8)).map { _ in letterOrNumber[generator.integer(in: 0 ..< letterOrNumber.count)] })
                }
                let defaultValues = names.map { _ in value() }
                let changedNames = (0 ..< generator.integer(in: 0 ... 6)).map { _ in generator.integer(in: 0 ..< names.count) }
                let changedValues = (0 ..< 6).map { _ in value() }
                let (baseURL, requested, sameOrigin) = targets[generator.integer(in: 0 ..< targets.count)]
                var defaults = HTTPFields()
                var expected: [String: String] = [:]
                for (name, value) in zip(names, defaultValues) {
                    defaults[name] = value
                    // Fields for another origin than the base's start with none of the defaults.
                    if sameOrigin {
                        expected[name.canonicalName] = value
                    }
                }
                // A nil value removes the field.
                let changes: [(name: HTTPField.Name, value: String?)] = zip(changedNames, changedValues).map { (names[$0], $1) }
                for change in changes {
                    expected[change.name.canonicalName] = change.value
                }
                let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
                Container.RESTServiceURLSessionTransport.useProduction()
                let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: defaults, session: session)
                let sut = Container.RESTService(configuration)

                _ = try await sut.get(requested) { request in
                    var request = request
                    for change in changes {
                        request.headerFields[change.name] = change.value
                    }
                    return request
                }.execute()

                let sent = try #require(session.receivedRequests.first)
                for key in modelKeys {
                    let name = try #require(HTTPField.Name(key))
                    let actual = sent.headerFields[name]
                    #expect(actual == expected[key])
                }
            }
        }
    }
}
