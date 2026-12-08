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
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTService: thrown error descriptions", .timeLimit(.minutes(1)))
struct HTTPErrorDescriptionTests {
    @Test("A thrown error describes itself by its status code and method alone, without the request's path or query")
    func thrownDescriptionHasNoUserData() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users/alice@example.com?token=secret")
            let expected: String = "HTTPClientError(404, GET)"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notFound, body: Data("alice".utf8))))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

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
}
