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
import Sampling
import Testing
import URLMacro

@Suite("HTTPClientError and HTTPServerError: initializers and descriptions", .timeLimit(.minutes(1)))
struct HTTPErrorInitializerTests {
    @Test("An HTTPClientError is made from any 4xx, carrying the request, response, body and URL", arguments: [400, 429, 499])
    func clientErrorFromClientStatus(code: Int) throws {
        let url = #URL("https://example.com/users")
        let expectedRequest = HTTPRequest(method: .get, url: url)
        let expectedResponse = HTTPResponse(status: HTTPResponse.Status(code: code), headerFields: [.retryAfter: "1"])
        let expectedData = Data("slow down".utf8)
        let expectedURL = #URL("https://example.com/v2/users")

        let actual = try HTTPClientError(request: expectedRequest, response: expectedResponse, data: expectedData, url: expectedURL)

        #expect(actual.status == expectedResponse.status)
        #expect(actual.request == expectedRequest)
        #expect(actual.response == expectedResponse)
        #expect(actual.data == expectedData)
        #expect(actual.url == expectedURL)
    }

    @Test("An HTTPClientError from a status outside 400 through 499 throws NotClientErrorStatus", arguments: [100, 200, 399, 500, 599])
    func clientErrorFromOtherStatusThrows(code: Int) throws {
        let url = #URL("https://example.com/users")
        let request = HTTPRequest(method: .get, url: url)
        let response = HTTPResponse(status: HTTPResponse.Status(code: code))

        #expect(throws: NotClientErrorStatus()) { try HTTPClientError(request: request, response: response, data: Data(), url: url) }
    }

    @Test("An HTTPServerError is made from any 5xx, carrying the request, response, body and URL", arguments: [500, 503, 599])
    func serverErrorFromServerStatus(code: Int) throws {
        let url = #URL("https://example.com/users")
        let expectedRequest = HTTPRequest(method: .put, url: url)
        let expectedResponse = HTTPResponse(status: HTTPResponse.Status(code: code), headerFields: [.retryAfter: "1"])
        let expectedData = Data("down".utf8)
        let expectedURL = #URL("https://example.com/v2/users")

        let actual = try HTTPServerError(request: expectedRequest, response: expectedResponse, data: expectedData, url: expectedURL)

        #expect(actual.status == expectedResponse.status)
        #expect(actual.request == expectedRequest)
        #expect(actual.response == expectedResponse)
        #expect(actual.data == expectedData)
        #expect(actual.url == expectedURL)
    }

    @Test("An HTTPServerError from a status outside 500 through 599 throws NotServerErrorStatus", arguments: [100, 200, 399, 400, 499])
    func serverErrorFromOtherStatusThrows(code: Int) throws {
        let url = #URL("https://example.com/users")
        let request = HTTPRequest(method: .get, url: url)
        let response = HTTPResponse(status: HTTPResponse.Status(code: code))

        #expect(throws: NotServerErrorStatus()) { try HTTPServerError(request: request, response: response, data: Data(), url: url) }
    }

    @Test("Each initializer succeeds exactly for its class's codes, by the code's first digit", .tags(.randomized))
    func initializersMatchClass() async throws {
        let url = #URL("https://example.com/users")
        let request = HTTPRequest(method: .get, url: url)

        // propertyCheck draws only each case's seed, which a failure reports; the case's values come
        // from a SwiftPRNG generator with that seed, so the seed reproduces it on every platform, with
        // `seeds` set to `Gen<UInt64>.always(<seed>)`.
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 200, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let code = generator.integer(in: 100 ... 999)
            let expectedClient = code / 100 == 4
            let expectedServer = code / 100 == 5
            let response = HTTPResponse(status: HTTPResponse.Status(code: code))

            let actualClient = (try? HTTPClientError(request: request, response: response, data: Data(), url: url)) != nil
            let actualServer = (try? HTTPServerError(request: request, response: response, data: Data(), url: url)) != nil

            #expect(actualClient == expectedClient)
            #expect(actualServer == expectedServer)
        }
    }

    @Test("A thrown error describes itself by its status code and method alone, without the request's path or query")
    func thrownDescriptionHasNoUserData() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/alice@example.com?token=secret")
            let expected: String = "HTTPClientError(404, GET)"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notFound, body: Data("alice".utf8))))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = try #require(await #expect(throws: HTTPClientError.self) { try await execute() })
            let actual = "\(error)"
            let actualReflecting = String(reflecting: error)

            #expect(actual == expected)
            #expect(actualReflecting == expected)
        }
    }

    @Test("An error made for a request describes itself by its status code and method")
    func madeDescription() throws {
        let expected: String = "HTTPServerError(503, DELETE)"
        let request = HTTPRequest(method: .delete, scheme: "https", authority: "example.com", path: "/users/alice?token=secret")
        let sut = try HTTPServerError(request: request, response: HTTPResponse(status: .serviceUnavailable), data: Data("alice".utf8), url: #URL("https://api.example.com/resource"))

        let actual = sut.description

        #expect(actual == expected)
    }

    @Test("A constant describes itself by its status code alone", arguments: [
        (HTTPServerError.serviceUnavailable as any HTTPError, "HTTPServerError(503)"),
        (HTTPClientError.tooManyRequests, "HTTPClientError(429)"),
    ])
    func constantDescription(sut: any HTTPError, expected: String) {
        let actual = sut.description

        #expect(actual == expected)
    }
}
