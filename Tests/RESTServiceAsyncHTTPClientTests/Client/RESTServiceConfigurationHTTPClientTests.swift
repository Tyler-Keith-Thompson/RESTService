import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import NIOPosix
import RESTServiceAsyncHTTPClient
import Synchronization
import Testing
import URLMacro

@Suite("RESTServiceAsyncHTTPClient: a configuration over an HTTPClient", .timeLimit(.minutes(1)))
struct RESTServiceConfigurationHTTPClientTests {
    @Test("A configuration made with an HTTPClient sends through the transport RESTServiceAsyncHTTPClientTransport resolves for that client, beside its base URL and header fields")
    func configurationUsesItsClient() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/v1/users")
                    let request = HTTPRequest(method: .get, url: url)
                    let expectedBaseURL = #URL("https://api.example.com/v1/")
                    let expectedHeaderFields: HTTPFields = [.accept: "application/json"]
                    let expectedTransport = MockRESTServiceTransport()
                    given(expectedTransport)
                        .send(.any, body: .any)
                        .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
                    let other = MockRESTServiceTransport()
                    Container.RESTServiceAsyncHTTPClientTransport.register { resolved in
                        resolved.httpClient === httpClient ? expectedTransport : other
                    }

                    let actual = RESTServiceConfiguration(baseURL: expectedBaseURL, headerFields: expectedHeaderFields, httpClient: httpClient)
                    _ = try await actual.transport.send(request, body: nil)

                    #expect(actual.baseURL == expectedBaseURL)
                    #expect(actual.headerFields == expectedHeaderFields)
                    verify(expectedTransport).send(.value(request), body: .value(nil)).called(.once)
                    verify(other).send(.any, body: .any).called(.never)
                }
            }
        }
    }

    @Test("A configuration made with an HTTPClient streams through the transport RESTServiceAsyncHTTPClientTransport resolves for that client")
    func configurationStreamsThroughItsClient() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/v1/events")
                    let request = HTTPRequest(method: .get, url: url)
                    let expectedStatus: HTTPResponse.Status = .ok
                    let expectedTransport = MockRESTServiceTransport()
                    given(expectedTransport)
                        .stream(.any, body: .any)
                        .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: expectedStatus), body: HTTPBody(), url: url))
                    let other = MockRESTServiceTransport()
                    Container.RESTServiceAsyncHTTPClientTransport.register { resolved in
                        resolved.httpClient === httpClient ? expectedTransport : other
                    }
                    let sut = RESTServiceConfiguration(httpClient: httpClient)

                    let actual = try await sut.transport.stream(request, body: nil)

                    #expect(actual.response.status == expectedStatus)
                    verify(expectedTransport).stream(.value(request), body: .any).called(.once)
                    verify(other).stream(.any, body: .any).called(.never)
                }
            }
        }
    }

    @Test("A configuration made with only an HTTPClient has no base URL and no header fields")
    func configurationDefaults() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                withTestContainer {
                    let expectedHeaderFields: HTTPFields = [:]

                    let actual = RESTServiceConfiguration(httpClient: httpClient)

                    #expect(actual.baseURL == nil)
                    #expect(actual.headerFields == expectedHeaderFields)
                }
            }
        }
    }

    @Test("A configuration resolves its transport with the redirect limit it was made with, 20 when it was given none", arguments: [nil, 0, 3] as [Int?])
    func configurationPassesItsRedirectLimit(maximumRedirects: Int?) async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let request = HTTPRequest(method: .get, url: url)
                    let expected: Int = maximumRedirects ?? 20
                    let transport = MockRESTServiceTransport()
                    given(transport)
                        .send(.any, body: .any)
                        .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
                    let resolvedLimits = Mutex<[Int]>([])
                    Container.RESTServiceAsyncHTTPClientTransport.register { parameters in
                        resolvedLimits.withLock { $0.append(parameters.maximumRedirects) }
                        return transport
                    }
                    let sut = if let maximumRedirects {
                        RESTServiceConfiguration(httpClient: httpClient, maximumRedirects: maximumRedirects)
                    } else {
                        RESTServiceConfiguration(httpClient: httpClient)
                    }

                    _ = try await sut.transport.send(request, body: nil)

                    let actual = resolvedLimits.withLock { $0 }
                    #expect(actual == [expected])
                }
            }
        }
    }

    @Test("Making a configuration from an HTTPClient resolves no transport, so a test that mocks the client registers none")
    func makingConfigurationResolvesNoTransport() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let expected = Data("users".utf8)
                    let response = RESTServiceResponse(data: expected, response: HTTPResponse(status: .ok), url: url)
                    let mock = MockRESTService()
                    given(mock)
                        .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
                        .willProduce { _, _, _, _ in DeferredTask { response }.eraseToAnyUnitOfWork() }
                    Container.RESTService.register { _ in mock }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let actual = try await sut.get(url).execute()

                    #expect(actual.data == expected)
                }
            }
        }
    }

    @Test("A transport registered after the configuration is made, before the request is sent, is the one the request goes through")
    func registrationAfterConfigurationIsHonored() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let configuration = RESTServiceConfiguration(httpClient: httpClient)
                    let transport = MockRESTServiceTransport()
                    given(transport)
                        .send(.any, body: .any)
                        .willReturn(response)
                    Container.RESTServiceAsyncHTTPClientTransport.register { _ in transport }
                    let sut = Container.RESTService(configuration)

                    _ = try await sut.get(url).execute()

                    verify(transport).send(.any, body: .any).called(.once)
                }
            }
        }
    }

    @Test("A configuration made before the transport is opted into production sends through the real AsyncHTTPClient transport to the server")
    func productionAfterConfigurationSendsOverClient() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expectedBody = Data("users".utf8)
                    let expectedTarget: String = "/users"
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let configuration = RESTServiceConfiguration(httpClient: httpClient)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTService(configuration)

                    let sending = Task { try await sut.get(url).execute() }
                    defer { sending.cancel() }
                    let connection = try await server.accept()
                    let received = try await connection.receiveRequest()
                    try await connection.respond(body: expectedBody)
                    let actual = try await sending.value

                    #expect(actual.data == expectedBody)
                    #expect(received.head.uri == expectedTarget)
                }
            }
        }
    }

    @Test("A configuration made in a nested container sends through the transport registered there, even when it first sends after that scope ends")
    func nestedContainerRegistrationHoldsAfterScope() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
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
                    Container.RESTServiceAsyncHTTPClientTransport.register { _ in other }
                    let sut = withNestedContainer {
                        Container.RESTServiceAsyncHTTPClientTransport.register { _ in expectedTransport }
                        return RESTServiceConfiguration(httpClient: httpClient)
                    }

                    _ = try await sut.transport.send(request, body: nil)

                    verify(expectedTransport).send(.value(request), body: .value(nil)).called(.once)
                    verify(other).send(.any, body: .any).called(.never)
                }
            }
        }
    }

    @Test("A configuration first sending from a detached task resolves its transport in the container it was made in")
    func detachedSendResolvesInCreatingContainer() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let request = HTTPRequest(method: .get, url: url)
                    let transport = MockRESTServiceTransport()
                    given(transport)
                        .send(.any, body: .any)
                        .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
                    Container.RESTServiceAsyncHTTPClientTransport.register { _ in transport }
                    let sut = RESTServiceConfiguration(httpClient: httpClient)

                    _ = try await Task.detached { try await sut.transport.send(request, body: nil) }.value

                    verify(transport).send(.value(request), body: .value(nil)).called(.once)
                }
            }
        }
    }

    @Test("A configuration resolves its transport once and sends every request through that one transport")
    func transportResolvedOncePerConfiguration() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let request = HTTPRequest(method: .get, url: url)
                    let expectedResolutions: Int = 1
                    let resolutions = Mutex(0)
                    let transport = MockRESTServiceTransport()
                    given(transport)
                        .send(.any, body: .any)
                        .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
                    Container.RESTServiceAsyncHTTPClientTransport.register { _ in
                        resolutions.withLock { $0 += 1 }
                        return transport
                    }
                    let sut = RESTServiceConfiguration(httpClient: httpClient)

                    _ = try await sut.transport.send(request, body: nil)
                    _ = try await sut.transport.send(request, body: nil)

                    let actual = resolutions.withLock { $0 }
                    #expect(actual == expectedResolutions)
                    verify(transport).send(.value(request), body: .value(nil)).called(2)
                }
            }
        }
    }

    @Test("A client built from a configuration over an HTTPClient sends through the transport registered on RESTServiceAsyncHTTPClientTransport")
    func clientSendsThroughRegisteredTransport() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
                    let transport = MockRESTServiceTransport()
                    given(transport)
                        .send(.any, body: .any)
                        .willReturn(response)
                    Container.RESTServiceAsyncHTTPClientTransport.register { _ in transport }
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    _ = try await sut.get(url).execute()

                    verify(transport).send(.any, body: .any).called(.once)
                }
            }
        }
    }
}
