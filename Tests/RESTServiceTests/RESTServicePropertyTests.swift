// Property tests against a naive reference: whatever a stub answers is the response, field for field.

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
    @Test("A GET's response is the stub's status, header fields and body, whatever they are", .tags(.randomized))
    func responseRoundTrip() async throws {
        // Distinct names, so the session never merges two fields into one; values a header field
        // holds unchanged (no surrounding whitespace).
        let names: [HTTPField.Name] = [.contentType, .eTag, .cacheControl, .lastModified, try #require(HTTPField.Name("X-Request-ID"))]
        let status = Gen.int(in: 100 ... 599)
        let body = Gen.uint8().array(of: 0 ... 64).map { Data($0) }
        let values = Gen.letterOrNumber.string(of: 1 ... 12).array(of: names.count)
        let present = Gen.bool().array(of: names.count)
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            Container.RESTService.useProduction()

            await propertyCheck(count: 200, input: status, body, values, present) { status, body, values, present in
                var fields = HTTPFields()
                for index in names.indices where present[index] {
                    fields[names[index]] = values[index]
                }
                let expected = Response(body: body, httpResponse: HTTPResponse(status: .init(code: status), headerFields: fields))
                let session = URLSession.stubbed(
                    NetworkStub(url, respond: StubbedResponse(status: .init(code: status), headerFields: fields, body: body))
                )
                // A container per iteration, so each registration is dropped with it rather than
                // stacking on the test container's for the rest of the check.
                try await withNestedContainer {
                    Container.urlSession.register { session }
                    let sut = Container.RESTService()

                    let actual = try await sut.get(url).execute()

                    #expect(actual == expected)
                }
            }
        }
    }
}
