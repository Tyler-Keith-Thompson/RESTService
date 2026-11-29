// Property tests against a naive reference: the request the stub sees is the method and body
// asked for, and whatever the stub answers is the response, field for field, except that a HEAD
// response has no body.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("RESTService: properties", .timeLimit(.minutes(1)))
struct RESTServicePropertyTests {
    @Test("A request sends its method and body, and its response is the stub's status, header fields and body, whatever they are", .tags(.randomized))
    func requestRoundTrip() async throws {
        // Distinct names, so the session never merges two fields into one; values a header field
        // holds unchanged (no surrounding whitespace).
        let names: [HTTPField.Name] = [.contentType, .eTag, .cacheControl, .lastModified, try #require(HTTPField.Name("X-Request-ID"))]
        // GET is drawn without a body. The stub receives a GET body (the fuzzer sends them), but
        // a real socket refuses one, so this check keeps to requests a server could see.
        let methods: [HTTPRequest.Method] = [
            .get, .head, .post, .put, .patch, .delete, .options, .trace, .connect, try #require(HTTPRequest.Method("PURGE")),
        ]
        let method = Gen.int(in: 0 ... methods.count - 1)
        let requestBody = Gen.uint8().array(of: 0 ... 64).map { Data($0) }.optional()
        let status = Gen.int(in: 100 ... 599)
        let body = Gen.uint8().array(of: 0 ... 64).map { Data($0) }
        let values = Gen.letterOrNumber.string(of: 1 ... 12).array(of: names.count)
        let present = Gen.bool().array(of: names.count)
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            Container.RESTService.useProduction()

            await propertyCheck(count: 200, input: method, requestBody, status, body, values, present) { method, requestBody, status, body, values, present in
                let method = methods[method]
                let requestBody = method == .get ? nil : requestBody
                var fields = HTTPFields()
                for index in names.indices where present[index] {
                    fields[names[index]] = values[index]
                }
                let expected = Response(
                    body: method == .head ? Data() : body,
                    httpResponse: HTTPResponse(status: .init(code: status), headerFields: fields)
                )
                let expectedMethods: [HTTPRequest.Method] = [method]
                let expectedBodies: [Data] = [requestBody ?? Data()]
                let session = URLSession.stubbed(
                    NetworkStub(url, method: method, respond: StubbedResponse(status: .init(code: status), headerFields: fields, body: body))
                )
                // A container per iteration, so each registration is dropped with it rather than
                // stacking on the test container's for the rest of the check.
                try await withNestedContainer {
                    Container.urlSession.register { session }
                    let sut = Container.RESTService()

                    let actual = try await sut.request(url, method: method, body: requestBody).execute()

                    #expect(actual == expected)
                    #expect(session.receivedRequests.map(\.method) == expectedMethods)
                    #expect(session.receivedBodies == expectedBodies)
                }
            }
        }
    }
}
