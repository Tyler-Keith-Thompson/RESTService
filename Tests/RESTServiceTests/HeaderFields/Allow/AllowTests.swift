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

@Suite("Allow, read from the errors the client throws", .timeLimit(.minutes(1)))
struct AllowTests {
    @Test("A 405's Allow parses into its methods, read from the thrown HTTPClientError")
    func methodNotAllowedCarriesAllow() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/items/1")
            let expected: [HTTPRequest.Method] = [.get, .head, .put]
            let session = URLSession.stubbed(NetworkStub(url, method: .delete, respond: StubbedResponse(status: .methodNotAllowed, headerFields: [.allow: "GET, HEAD, PUT"])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func delete() async throws {
                _ = try await sut.delete(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.methodNotAllowed) { try await delete() }

            let actual = try #require(try error?.response?.headerFields.value(Allow.self))
            #expect(actual.methods == expected)
        }
    }

    @Test("A 405 with an empty Allow reads as a resource that allows no methods")
    func methodNotAllowedWithEmptyAllow() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/items/1")
            let expected: [HTTPRequest.Method] = []
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .methodNotAllowed, headerFields: [.allow: ""])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.methodNotAllowed) { try await get() }

            let actual = try #require(try error?.response?.headerFields.value(Allow.self))
            #expect(actual.methods == expected)
        }
    }
}
