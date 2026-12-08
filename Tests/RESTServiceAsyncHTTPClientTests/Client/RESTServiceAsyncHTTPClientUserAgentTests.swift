// The User-Agent a server receives from the production client over an HTTPClient (RFC 9110
// §10.1.5), read from the request head the HTTP/1.1 server on a Unix domain socket parsed:
// RESTService by default, the configuration's userAgent, the request modifier's, and none with a
// userAgent of nil, as AsyncHTTPClient adds none of its own.

import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import NIOHTTP1
import RESTServiceAsyncHTTPClient
import Testing
import URLMacro

@Suite("RESTServiceAsyncHTTPClient: User-Agent", .timeLimit(.minutes(1)))
struct RESTServiceAsyncHTTPClientUserAgentTests {
    @Test("A request over an HTTPClient reaches the server with User-Agent: RESTService by default")
    func defaultUserAgentReachesServer() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected: [String] = ["RESTService"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task { try await sut.get(url).execute() }
                    let connection = try await server.accept()
                    let received = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await sending.value

                    #expect(received.head.headers["User-Agent"] == expected)
                }
            }
        }
    }

    @Test("A configuration's userAgent reaches the server in place of the library's")
    func configuredUserAgentReachesServer() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let userAgent = try UserAgent(Product(name: "Weather", version: "2.4"), [.comment("server")])
                    let expected: [String] = ["Weather/2.4 (server)"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(userAgent: userAgent, httpClient: httpClient))

                    let sending = Task { try await sut.get(url).execute() }
                    let connection = try await server.accept()
                    let received = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await sending.value

                    #expect(received.head.headers["User-Agent"] == expected)
                }
            }
        }
    }

    @Test("A User-Agent the request modifier sets reaches the server in place of the configuration's")
    func modifierUserAgentReachesServer() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let userAgent = try UserAgent(Product(name: "Weather", version: "2.4"))
                    let expected: [String] = ["Weather/2.4"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task {
                        try await sut.get(url) {
                            var request = $0
                            request.headerFields.setValue(userAgent)
                            return request
                        }.execute()
                    }
                    let connection = try await server.accept()
                    let received = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await sending.value

                    #expect(received.head.headers["User-Agent"] == expected)
                }
            }
        }
    }

    @Test("With no userAgent, a request over an HTTPClient reaches the server with no User-Agent")
    func noUserAgentReachesServerWithout() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected: [String] = []
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(userAgent: nil, httpClient: httpClient))

                    let sending = Task { try await sut.get(url).execute() }
                    let connection = try await server.accept()
                    let received = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await sending.value

                    #expect(received.head.headers["User-Agent"] == expected)
                }
            }
        }
    }
}
