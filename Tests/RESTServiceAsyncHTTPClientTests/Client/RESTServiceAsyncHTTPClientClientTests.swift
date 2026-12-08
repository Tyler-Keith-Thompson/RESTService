import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import NIOHTTP1
import RESTServiceAsyncHTTPClient
// AsyncHTTPClient has an HTTPClientError of its own, and `RESTService.HTTPClientError` names the
// protocol's member, not the module's type; a scoped import picks the module's.
import struct RESTService.HTTPClientError
import Testing
import URLMacro

@Suite("RESTServiceAsyncHTTPClient: the production client over an HTTPClient", .timeLimit(.minutes(1)))
struct RESTServiceAsyncHTTPClientClientTests {
    @Test("The production client, resolved with one import over an HTTPClient, resolves a relative URL against an http+unix base URL, sends the configured request and gets the server's answer")
    func productionClientOverHTTPClient() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let baseURL = try #require(server.url("/v1/"))
                    let url = #URL("users?page=2")
                    let expectedURL = try #require(server.url("/v1/users?page=2"))
                    let expectedTarget: String = "/v1/users?page=2"
                    let expectedStatus: HTTPResponse.Status = .ok
                    let expectedBody = Data(#"[{"name":"Ada"}]"#.utf8)
                    let expectedAccept: [String] = ["application/json"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, headerFields: [.accept: "application/json"], httpClient: httpClient))

                    let sending = Task { try await sut.get(url).execute() }
                    let connection = try await server.accept()
                    let received = try await connection.receiveRequest()
                    try await connection.respond(body: expectedBody)
                    let actual = try await sending.value

                    #expect(actual.response.status == expectedStatus)
                    #expect(actual.data == expectedBody)
                    #expect(actual.url == expectedURL)
                    #expect(received.head.uri == expectedTarget)
                    #expect(received.head.headers["Accept"] == expectedAccept)
                }
            }
        }
    }

    @Test("The production client over an HTTPClient throws HTTPClientError for a 404, carrying the body")
    func productionClientThrowsClientError() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users/0"))
                    let expectedBody = Data("missing".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task { try await sut.get(url).execute() }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: .notFound, body: expectedBody)

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    let actual = await #expect(throws: HTTPClientError.notFound) { try await awaitSending() }
                    #expect(actual?.data == expectedBody)
                }
            }
        }
    }

    @Test("The production client over an HTTPClient throws transportFailed with the failure's category, carrying the request")
    func productionClientThrowsTransportFailure() async throws {
        var configuration = HTTPClient.Configuration()
        configuration.redirectConfiguration = .disallow
        configuration.connectionPool.retryConnectionEstablishment = false
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: configuration) { httpClient in
                    let url = try #require(URL(httpURLWithSocketPath: "\(server.socketPath).missing", uri: "/users"))
                    let expectedFailure = TransportFailure.notSent
                    let expectedMethod: HTTPRequest.Method = .get
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    func get() async throws {
                        _ = try await sut.get(url).execute()
                    }
                    let actual = await #expect(throws: RESTServiceError.self) { try await get() }

                    let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = actual { failure } else { nil }
                    let actualMethod: HTTPRequest.Method? = if case .transportFailed(_, let request) = actual { request?.method } else { nil }
                    #expect(actualFailure == expectedFailure)
                    #expect(actualMethod == expectedMethod)
                }
            }
        }
    }
}
