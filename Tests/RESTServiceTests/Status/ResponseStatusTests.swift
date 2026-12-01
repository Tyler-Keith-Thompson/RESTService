import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

@Suite("HTTPResponse: status", .timeLimit(.minutes(1)))
struct ResponseStatusTests {
    @Test("A response's status is the one the server sent", arguments: [
        HTTPResponse.Status.ok, .noContent, .multipleChoices, .notModified,
    ])
    func statusFromServer(expected: HTTPResponse.Status) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: expected)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute().response.status

            #expect(actual == expected)
        }
    }

    @Test("A status's kind is its class, by the code's first digit, at each class's boundaries", arguments: [
        (100, HTTPResponse.Status.Kind.informational), (101, .informational), (199, .informational),
        (200, .successful), (204, .successful), (299, .successful),
        (300, .redirection), (304, .redirection), (399, .redirection),
        (400, .clientError), (404, .clientError), (499, .clientError),
        (500, .serverError), (503, .serverError), (599, .serverError),
    ])
    func kindAtBoundaries(code: Int, expected: HTTPResponse.Status.Kind) {
        let sut = HTTPResponse(status: HTTPResponse.Status(code: code))

        let actual = sut.status.kind

        #expect(actual == expected)
    }

    @Test("A code outside 100 through 599 is an invalid status", arguments: [0, 99, 600, 999])
    func invalidKind(code: Int) {
        let expected = HTTPResponse.Status.Kind.invalid
        let sut = HTTPResponse(status: HTTPResponse.Status(code: code))

        let actual = sut.status.kind

        #expect(actual == expected)
    }

    @Test("The statuses RFC 9110 calls heuristically cacheable, and 451, which RFC 7725 calls cacheable by default, are", arguments: [200, 203, 204, 206, 300, 301, 308, 404, 405, 410, 414, 451, 501])
    func heuristicallyCacheable(code: Int) {
        let sut = HTTPResponse.Status(code: code)

        let actual = sut.isHeuristicallyCacheable

        #expect(actual)
    }

    @Test("Statuses beside the heuristically cacheable ones, and the other classes' boundaries, are not", arguments: [
        100, 199, 201, 202, 205, 207, 299, 302, 303, 304, 307, 399, 400, 401, 403, 406, 409, 411, 413, 415, 429, 450, 452, 499, 500, 502, 503, 599, 0, 600,
    ])
    func notHeuristicallyCacheable(code: Int) {
        let sut = HTTPResponse.Status(code: code)

        let actual = sut.isHeuristicallyCacheable

        #expect(!actual)
    }

    @Test("A response is rate limited at 429 alone, with or without a Retry-After field", arguments: [
        (428, false, false), (428, true, false), (429, false, true), (429, true, true), (430, true, false),
        (502, true, false), (503, false, false), (503, true, false), (504, true, false), (200, true, false),
    ])
    func rateLimitedCases(code: Int, hasRetryAfter: Bool, expected: Bool) {
        let headerFields: HTTPFields = hasRetryAfter ? [.retryAfter: "30"] : [:]
        let sut = HTTPResponse(status: HTTPResponse.Status(code: code), headerFields: headerFields)

        let actual = sut.isRateLimited

        #expect(actual == expected)
    }
}
