import Afluent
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
import Synchronization
import Testing
import URLMacro

@Suite("RESTServiceURLSession: a configuration over a session", .timeLimit(.minutes(1)))
struct RESTServiceConfigurationSessionTests {
    @Test("A configuration made with no arguments has no base URL and no header fields, and sends through the transport RESTServiceURLSessionTransport resolves for the shared session")
    func defaultConfigurationUsesSharedSession() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let request = HTTPRequest(method: .get, url: url)
            let expectedHeaderFields: HTTPFields = [:]
            let expectedTransport = MockRESTServiceTransport()
            given(expectedTransport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            let other = MockRESTServiceTransport()
            Container.RESTServiceURLSessionTransport.register { session in
                session === URLSession.shared ? expectedTransport : other
            }

            let actual = RESTServiceConfiguration()
            _ = try await actual.transport.send(request, body: nil)

            #expect(actual.baseURL == nil)
            #expect(actual.headerFields == expectedHeaderFields)
            verify(expectedTransport).send(.value(request), body: .value(nil)).called(.once)
            verify(other).send(.any, body: .any).called(.never)
        }
    }

    @Test("A configuration made with a session sends through the transport RESTServiceURLSessionTransport resolves for that session, beside its base URL and header fields")
    func sessionConfigurationUsesItsSession() async throws {
        try await withTestContainer {
            let session = URLSession(configuration: .ephemeral)
            let url = #URL("https://api.example.com/v1/users")
            let request = HTTPRequest(method: .get, url: url)
            let expectedBaseURL = #URL("https://api.example.com/v1/")
            let expectedHeaderFields: HTTPFields = [.accept: "application/json"]
            let expectedTransport = MockRESTServiceTransport()
            given(expectedTransport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            let other = MockRESTServiceTransport()
            Container.RESTServiceURLSessionTransport.register { resolved in
                resolved === session ? expectedTransport : other
            }

            let actual = RESTServiceConfiguration(baseURL: expectedBaseURL, headerFields: expectedHeaderFields, session: session)
            _ = try await actual.transport.send(request, body: nil)

            #expect(actual.baseURL == expectedBaseURL)
            #expect(actual.headerFields == expectedHeaderFields)
            verify(expectedTransport).send(.value(request), body: .value(nil)).called(.once)
            verify(other).send(.any, body: .any).called(.never)
        }
    }

    @Test("A configuration made with a session streams through the transport RESTServiceURLSessionTransport resolves for that session")
    func sessionConfigurationStreamsThroughItsSession() async throws {
        try await withTestContainer {
            let session = URLSession(configuration: .ephemeral)
            let url = #URL("https://api.example.com/v1/events")
            let request = HTTPRequest(method: .get, url: url)
            let expectedStatus: HTTPResponse.Status = .ok
            let expectedTransport = MockRESTServiceTransport()
            given(expectedTransport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: expectedStatus), body: HTTPBody(), url: url))
            let other = MockRESTServiceTransport()
            Container.RESTServiceURLSessionTransport.register { resolved in
                resolved === session ? expectedTransport : other
            }
            let sut = RESTServiceConfiguration(session: session)

            let actual = try await sut.transport.stream(request, body: nil)

            #expect(actual.response.status == expectedStatus)
            verify(expectedTransport).stream(.value(request), body: .any).called(.once)
            verify(other).stream(.any, body: .any).called(.never)
        }
    }

    @Test("Making a configuration from a session resolves no transport, so a test that mocks the client registers none")
    func makingConfigurationResolvesNoTransport() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expected = Data("users".utf8)
            let response = RESTServiceResponse(data: expected, response: HTTPResponse(status: .ok), url: url)
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { response }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { _ in mock }
            let sut = Container.RESTService(RESTServiceConfiguration(session: URLSession(configuration: .ephemeral)))

            let actual = try await sut.get(url).execute()

            #expect(actual.data == expected)
        }
    }

    @Test("A transport registered after the configuration is made, before the request is sent, is the one the request goes through")
    func registrationAfterConfigurationIsHonored() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(session: URLSession(configuration: .ephemeral))
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTServiceURLSessionTransport.register { _ in transport }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            verify(transport).send(.any, body: .any).called(.once)
        }
    }

    @Test("A configuration made before the transport is opted into production sends through the real URLSession transport over its stubbed session")
    func productionAfterConfigurationSendsOverSession() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expectedBody = Data("users".utf8)
            let expectedRequests: Int = 1
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expectedBody)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(actual.data == expectedBody)
            #expect(session.receivedRequests.count == expectedRequests)
        }
    }

    @Test("A configuration made in a nested container sends through the transport registered there, even when it first sends after that scope ends")
    func nestedContainerRegistrationHoldsAfterScope() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let request = HTTPRequest(method: .get, url: url)
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
            let expectedTransport = MockRESTServiceTransport()
            given(expectedTransport)
                .send(.any, body: .any)
                .willReturn(response)
            let other = MockRESTServiceTransport()
            given(other)
                .send(.any, body: .any)
                .willReturn(response)
            Container.RESTServiceURLSessionTransport.register { _ in other }
            let sut = withNestedContainer {
                Container.RESTServiceURLSessionTransport.register { _ in expectedTransport }
                return RESTServiceConfiguration(session: URLSession(configuration: .ephemeral))
            }

            _ = try await sut.transport.send(request, body: nil)

            verify(expectedTransport).send(.value(request), body: .value(nil)).called(.once)
            verify(other).send(.any, body: .any).called(.never)
        }
    }

    @Test("A configuration first sending from a detached task resolves its transport in the container it was made in")
    func detachedSendResolvesInCreatingContainer() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let request = HTTPRequest(method: .get, url: url)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTServiceURLSessionTransport.register { _ in transport }
            let sut = RESTServiceConfiguration(session: URLSession(configuration: .ephemeral))

            _ = try await Task.detached { try await sut.transport.send(request, body: nil) }.value

            verify(transport).send(.value(request), body: .value(nil)).called(.once)
        }
    }

    @Test("A configuration resolves its transport once and sends every request through that one transport")
    func transportResolvedOncePerConfiguration() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let request = HTTPRequest(method: .get, url: url)
            let expectedResolutions: Int = 1
            let resolutions = Mutex(0)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTServiceURLSessionTransport.register { _ in
                resolutions.withLock { $0 += 1 }
                return transport
            }
            let sut = RESTServiceConfiguration(session: URLSession(configuration: .ephemeral))

            _ = try await sut.transport.send(request, body: nil)
            _ = try await sut.transport.send(request, body: nil)

            let actual = resolutions.withLock { $0 }
            #expect(actual == expectedResolutions)
            verify(transport).send(.value(request), body: .value(nil)).called(2)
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
