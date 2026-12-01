import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import Mockable
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTServiceURLSession: a configuration over a session", .timeLimit(.minutes(1)))
struct RESTServiceConfigurationSessionTests {
    @Test("A configuration made with no arguments has no base URL, no header fields and the transport RESTServiceURLSessionTransport resolves for the shared session")
    func defaultConfigurationUsesSharedSession() {
        withTestContainer {
            let expectedHeaderFields: HTTPFields = [:]
            let expectedTransport = MockRESTServiceTransport()
            let other = MockRESTServiceTransport()
            Container.RESTServiceURLSessionTransport.register { session in
                session === URLSession.shared ? expectedTransport : other
            }

            let actual = RESTServiceConfiguration()

            #expect(actual.baseURL == nil)
            #expect(actual.headerFields == expectedHeaderFields)
            #expect(actual.transport as? MockRESTServiceTransport === expectedTransport)
        }
    }

    @Test("A configuration made with a session has the transport RESTServiceURLSessionTransport resolves for that session, beside its base URL and header fields")
    func sessionConfigurationUsesItsSession() {
        withTestContainer {
            let session = URLSession(configuration: .ephemeral)
            let expectedBaseURL = #URL("https://api.example.com/v1/")
            let expectedHeaderFields: HTTPFields = [.accept: "application/json"]
            let expectedTransport = MockRESTServiceTransport()
            let other = MockRESTServiceTransport()
            Container.RESTServiceURLSessionTransport.register { resolved in
                resolved === session ? expectedTransport : other
            }

            let actual = RESTServiceConfiguration(baseURL: expectedBaseURL, headerFields: expectedHeaderFields, session: session)

            #expect(actual.baseURL == expectedBaseURL)
            #expect(actual.headerFields == expectedHeaderFields)
            #expect(actual.transport as? MockRESTServiceTransport === expectedTransport)
        }
    }

    @Test("A client built from a configuration over a session sends through the transport registered on RESTServiceURLSessionTransport")
    func clientSendsThroughRegisteredTransport() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTServiceURLSessionTransport.register { _ in transport }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration())

            _ = try await sut.get(url).execute()

            verify(transport).send(.any, body: .any).called(.once)
        }
    }
}
