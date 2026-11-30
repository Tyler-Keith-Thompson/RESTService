// Property tests against a naive reference: the request the stub sees is the method and body
// asked for, and whatever the stub answers is the response, field for field, except that a HEAD
// response has no body; and the header fields sent are the configured ones (none for another
// origin than the base URL's) changed by the modifier's, as a dictionary keyed by lowercased name
// models them.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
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
        // too, as a TRACE with content throws (RESTServiceTraceTests).
        let methods: [HTTPRequest.Method] = [
            .get, .head, .post, .put, .patch, .delete, .options, .trace, try #require(HTTPRequest.Method("PURGE")),
        ]
        let method = Gen.int(in: 0 ... methods.count - 1)
        let requestBody = Gen.uint8().array(of: 0 ... 64).map { Data($0) }.optional()
        let status = Gen.int(in: 100 ... 599)
        let body = Gen.uint8().array(of: 0 ... 64).map { Data($0) }
        let values = Gen.letterOrNumber.string(of: 1 ... 12).array(of: names.count)
        let present = Gen.bool().array(of: names.count)
        await withTestContainer {
            let url = #URL("https://example.com/users")
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 200, input: method, requestBody, status, body, values, present) { method, requestBody, status, body, values, present in
                let method = methods[method]
                let requestBody = method == .get || method == .trace ? nil : requestBody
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
        let defaultValues = Gen.letterOrNumber.string(of: 1 ... 8).optional().array(of: names.count)
        let changedNames = Gen.int(in: 0 ... names.count - 1).array(of: 0 ... 6)
        let changedValues = Gen.letterOrNumber.string(of: 1 ... 8).optional().array(of: 6)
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
        let target = Gen.int(in: 0 ... targets.count - 1)
        await withTestContainer {
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 200, input: defaultValues, changedNames, changedValues, target) { defaultValues, changedNames, changedValues, target in
                let (baseURL, requested, sameOrigin) = targets[target]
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
