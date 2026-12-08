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
    @Test("A configuration made with an HTTPClient sends through the transport the maker on RESTServiceAsyncHTTPClientTransport makes for that client, beside its base URL and header fields")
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
                    Container.RESTServiceAsyncHTTPClientTransport.register {
                        { made, _ in made === httpClient ? expectedTransport : other }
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

    @Test("A configuration made with an HTTPClient streams through the transport the maker on RESTServiceAsyncHTTPClientTransport makes for that client")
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
                    Container.RESTServiceAsyncHTTPClientTransport.register {
                        { made, _ in made === httpClient ? expectedTransport : other }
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
                    Container.RESTServiceAsyncHTTPClientTransport.register { { _, _ in MockRESTServiceTransport() } }

                    let actual = RESTServiceConfiguration(httpClient: httpClient)

                    #expect(actual.baseURL == nil)
                    #expect(actual.headerFields == expectedHeaderFields)
                }
            }
        }
    }

    @Test("A configuration makes its transport with the redirect limit it was made with, 20 when it was given none", arguments: [nil, 0, 3] as [Int?])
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
                    let madeLimits = Mutex<[Int]>([])
                    Container.RESTServiceAsyncHTTPClientTransport.register {
                        { _, limit in
                            madeLimits.withLock { $0.append(limit) }
                            return transport
                        }
                    }
                    let sut = if let maximumRedirects {
                        RESTServiceConfiguration(httpClient: httpClient, maximumRedirects: maximumRedirects)
                    } else {
                        RESTServiceConfiguration(httpClient: httpClient)
                    }

                    _ = try await sut.transport.send(request, body: nil)

                    let actual = madeLimits.withLock { $0 }
                    #expect(actual == [expected])
                }
            }
        }
    }

    @Test("Making a configuration from an HTTPClient makes no transport: the maker registered on RESTServiceAsyncHTTPClientTransport is first called on its first request")
    func makingConfigurationMakesNoTransport() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let request = HTTPRequest(method: .get, url: url)
                    let expectedBefore: Int = 0
                    let expectedAfter: Int = 1
                    let made = Mutex(0)
                    let transport = MockRESTServiceTransport()
                    given(transport)
                        .send(.any, body: .any)
                        .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
                    Container.RESTServiceAsyncHTTPClientTransport.register {
                        { _, _ in
                            made.withLock { $0 += 1 }
                            return transport
                        }
                    }
                    let sut = RESTServiceConfiguration(httpClient: httpClient)

                    let actualBefore = made.withLock { $0 }
                    _ = try await sut.transport.send(request, body: nil)
                    let actualAfter = made.withLock { $0 }

                    #expect(actualBefore == expectedBefore)
                    #expect(actualAfter == expectedAfter)
                }
            }
        }
    }

    @Test("A test that mocks the client registers a maker on RESTServiceAsyncHTTPClientTransport, which is never called")
    func mockedClientNeverCallsTheMaker() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let expected = Data("users".utf8)
                    let expectedMade: Int = 0
                    let response = RESTServiceResponse(data: expected, response: HTTPResponse(status: .ok), url: url)
                    let made = Mutex(0)
                    let mock = MockRESTService()
                    given(mock)
                        .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
                        .willProduce { _, _, _, _ in DeferredTask { response }.eraseToAnyUnitOfWork() }
                    Container.RESTService.register { _ in mock }
                    Container.RESTServiceAsyncHTTPClientTransport.register {
                        { _, _ in
                            made.withLock { $0 += 1 }
                            return MockRESTServiceTransport()
                        }
                    }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let actual = try await sut.get(url).execute()

                    let actualMade = made.withLock { $0 }
                    #expect(actual.data == expected)
                    #expect(actualMade == expectedMade)
                }
            }
        }
    }

    @Test("A configuration keeps the maker registered when it was made, so a maker registered after it is never called")
    func registrationAfterConfigurationIsNotUsed() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let expectedTransport = MockRESTServiceTransport()
                    given(expectedTransport)
                        .send(.any, body: .any)
                        .willReturn(response)
                    let other = MockRESTServiceTransport()
                    Container.RESTServiceAsyncHTTPClientTransport.register { { _, _ in expectedTransport } }
                    let configuration = RESTServiceConfiguration(httpClient: httpClient)
                    Container.RESTServiceAsyncHTTPClientTransport.register { { _, _ in other } }
                    let sut = Container.RESTService(configuration)

                    _ = try await sut.get(url).execute()

                    verify(expectedTransport).send(.any, body: .any).called(.once)
                    verify(other).send(.any, body: .any).called(.never)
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
                    Container.RESTServiceAsyncHTTPClientTransport.register { { _, _ in other } }
                    let sut = withNestedContainer {
                        Container.RESTServiceAsyncHTTPClientTransport.register { { _, _ in expectedTransport } }
                        return RESTServiceConfiguration(httpClient: httpClient)
                    }

                    _ = try await sut.transport.send(request, body: nil)

                    verify(expectedTransport).send(.value(request), body: .value(nil)).called(.once)
                    verify(other).send(.any, body: .any).called(.never)
                }
            }
        }
    }

    @Test("A configuration first sending from a detached task sends through the transport registered in the container it was made in")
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
                    Container.RESTServiceAsyncHTTPClientTransport.register { { _, _ in transport } }
                    let sut = RESTServiceConfiguration(httpClient: httpClient)

                    _ = try await Task.detached { try await sut.transport.send(request, body: nil) }.value

                    verify(transport).send(.value(request), body: .value(nil)).called(.once)
                }
            }
        }
    }

    @Test("A configuration resolves the maker once and makes one transport, sending every request through it")
    func transportMadeOncePerConfiguration() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                try await withTestContainer {
                    let url = #URL("https://api.example.com/users")
                    let request = HTTPRequest(method: .get, url: url)
                    let expectedResolutions: Int = 1
                    let expectedMade: Int = 1
                    let resolutions = Mutex(0)
                    let made = Mutex(0)
                    let transport = MockRESTServiceTransport()
                    given(transport)
                        .send(.any, body: .any)
                        .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
                    Container.RESTServiceAsyncHTTPClientTransport.register {
                        resolutions.withLock { $0 += 1 }
                        return { _, _ in
                            made.withLock { $0 += 1 }
                            return transport
                        }
                    }
                    let sut = RESTServiceConfiguration(httpClient: httpClient)

                    _ = try await sut.transport.send(request, body: nil)
                    _ = try await sut.transport.send(request, body: nil)

                    let actualResolutions = resolutions.withLock { $0 }
                    let actualMade = made.withLock { $0 }
                    #expect(actualResolutions == expectedResolutions)
                    #expect(actualMade == expectedMade)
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
                    Container.RESTServiceAsyncHTTPClientTransport.register { { _, _ in transport } }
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
