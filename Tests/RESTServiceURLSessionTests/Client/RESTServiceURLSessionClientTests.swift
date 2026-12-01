import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTServiceURLSession: the production client over a stubbed session", .timeLimit(.minutes(1)))
struct RESTServiceURLSessionClientTests {
    @Test("The production client, resolved with one import over a URLProtocol-stubbed session, gets the server's answer and sends the configured request")
    func productionClientOverStubbedSession() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("users")
            let expectedURL = #URL("https://api.example.com/v1/users")
            let expectedStatus: HTTPResponse.Status = .ok
            let expectedBody = Data(#"[{"name":"Ada"}]"#.utf8)
            let expectedAccept: String = "application/json"
            let session = URLSession.stubbed(NetworkStub(expectedURL, respond: StubbedResponse(body: expectedBody)))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, headerFields: [.accept: "application/json"], session: session))

            let actual = try await sut.get(url).execute()

            #expect(actual.response.status == expectedStatus)
            #expect(actual.data == expectedBody)
            #expect(actual.url == expectedURL)
            #expect(session.receivedRequests.first?.headerFields[.accept] == expectedAccept)
        }
    }

    @Test("The production client over a stubbed session throws HTTPClientError for a 404, carrying the body")
    func productionClientThrowsClientError() async throws {
        await withTestContainer {
            let url = #URL("https://api.example.com/users/0")
            let expectedBody = Data("missing".utf8)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notFound, body: expectedBody)))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let actual = await #expect(throws: HTTPClientError.notFound) { try await get() }

            #expect(actual?.data == expectedBody)
        }
    }

    @Test("The production client over a stubbed session throws transportFailed with the URLError's category, carrying the request")
    func productionClientThrowsTransportFailure() async throws {
        await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expected = TransportFailure.notSent
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.notConnectedToInternet)))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let actual = await #expect(throws: RESTServiceError.self) { try await get() }

            let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = actual { failure } else { nil }
            #expect(actualFailure == expected)
        }
    }
}
