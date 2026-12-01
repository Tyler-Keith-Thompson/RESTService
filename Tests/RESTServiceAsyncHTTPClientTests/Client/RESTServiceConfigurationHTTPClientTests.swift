import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import NIOPosix
import RESTServiceAsyncHTTPClient
import Testing
import URLMacro

@Suite("RESTServiceAsyncHTTPClient: a configuration over an HTTPClient", .timeLimit(.minutes(1)))
struct RESTServiceConfigurationHTTPClientTests {
    @Test("A configuration made with an HTTPClient has the transport RESTServiceAsyncHTTPClientTransport resolves for that client, beside its base URL and header fields")
    func configurationUsesItsClient() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup) { httpClient in
                withTestContainer {
                    let expectedBaseURL = #URL("https://api.example.com/v1/")
                    let expectedHeaderFields: HTTPFields = [.accept: "application/json"]
                    let expectedTransport = MockRESTServiceTransport()
                    let other = MockRESTServiceTransport()
                    Container.RESTServiceAsyncHTTPClientTransport.register { resolved in
                        resolved === httpClient ? expectedTransport : other
                    }

                    let actual = RESTServiceConfiguration(baseURL: expectedBaseURL, headerFields: expectedHeaderFields, httpClient: httpClient)

                    #expect(actual.baseURL == expectedBaseURL)
                    #expect(actual.headerFields == expectedHeaderFields)
                    #expect(actual.transport as? MockRESTServiceTransport === expectedTransport)
                }
            }
        }
    }

    @Test("A configuration made with only an HTTPClient has no base URL and no header fields")
    func configurationDefaults() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup) { httpClient in
                withTestContainer {
                    let expectedHeaderFields: HTTPFields = [:]
                    let transport = MockRESTServiceTransport()
                    Container.RESTServiceAsyncHTTPClientTransport.register { _ in transport }

                    let actual = RESTServiceConfiguration(httpClient: httpClient)

                    #expect(actual.baseURL == nil)
                    #expect(actual.headerFields == expectedHeaderFields)
                }
            }
        }
    }

    @Test("A client built from a configuration over an HTTPClient sends through the transport registered on RESTServiceAsyncHTTPClientTransport")
    func clientSendsThroughRegisteredTransport() async throws {
        try await MultiThreadedEventLoopGroup.withEventLoopGroup(numberOfThreads: 1) { eventLoopGroup in
            try await HTTPClient.withHTTPClient(eventLoopGroup: eventLoopGroup) { httpClient in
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
