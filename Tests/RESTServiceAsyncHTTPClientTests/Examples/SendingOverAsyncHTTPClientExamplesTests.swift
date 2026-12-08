// The examples of the "Sending over AsyncHTTPClient" article, verbatim, so the article cannot
// drift from the code. This file imports AsyncHTTPClient and RESTServiceAsyncHTTPClient, as the
// article's "Two errors named HTTPClientError" example does, so that example compiles here as it
// would for a caller.

import AsyncHTTPClient
import DependencyInjection
import Foundation
import Logging
import RESTServiceAsyncHTTPClient
import Testing
import URLMacro

// Sending over AsyncHTTPClient, The client's lifetime: from here to the end of
// `withForecastClient(baseURL:_:)`.
/// Runs `body` with a client for the forecast service at `baseURL`, over an HTTP client of its
/// own that gives up on a connection after 5 seconds, and on a response after 30 seconds without
/// a byte, leaves redirects to the transport, and is shut down when `body` returns or throws.
func withForecastClient<Result>(baseURL: URL, _ body: (any RESTService) async throws -> Result) async throws -> Result {
    var configuration = HTTPClient.Configuration()
    configuration.timeout = HTTPClient.Configuration.Timeout(connect: .seconds(5), read: .seconds(30))
    configuration.redirectConfiguration = .disallow
    return try await HTTPClient.withHTTPClient(configuration: configuration) { httpClient in
        try await body(Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, httpClient: httpClient)))
    }
}

// Sending over AsyncHTTPClient, Two errors named HTTPClientError.
/// The forecast for `city`, or `nil` when the service has none for it.
func forecast(for city: URL, from client: any RESTService) async throws -> Data? {
    do {
        return try await client.get(city).execute().data
    } catch HTTPErrors.HTTPClientError.notFound {
        return nil
    }
}

@Suite("Article examples: sending over AsyncHTTPClient", .timeLimit(.minutes(1)))
struct SendingOverAsyncHTTPClientExamplesTests {
    @Test("The forecast client sends relative URLs to its base URL over its own HTTP client, and gets the server's answer")
    func forecastClientSendsToItsBaseURL() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                let baseURL = try #require(server.url("/forecast/"))
                let city = #URL("oslo")
                let expectedTarget: String = "/forecast/oslo"
                let expectedBody = Data("sunny".utf8)
                Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                Container.RESTService.useProduction()
                Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

                let actual = try await withForecastClient(baseURL: baseURL) { client in
                    let sending = Task { try await client.get(city).execute() }
                    let connection = try await server.accept()
                    let received = try await connection.receiveRequest()
                    try await connection.respond(body: expectedBody)
                    return (target: received.head.uri, body: try await sending.value.data)
                }

                #expect(actual.target == expectedTarget)
                #expect(actual.body == expectedBody)
            }
        }
    }

    @Test("In a file importing AsyncHTTPClient, HTTPErrors.HTTPClientError.notFound catches RESTService's 404 from the AsyncHTTPClient transport, so the forecast is nil")
    func forecastIsNilForNotFound() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let city = try #require(server.url("/forecast/atlantis"))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let client = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task { try await forecast(for: city, from: client) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: .notFound, body: Data("no such city".utf8))
                    let actual = try await sending.value

                    #expect(actual == nil)
                }
            }
        }
    }

    @Test("In a file importing AsyncHTTPClient, a 4xx other than 404 still throws RESTService's HTTPErrors.HTTPClientError, not AsyncHTTPClient's")
    func forecastThrowsOtherClientErrors() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let city = try #require(server.url("/forecast/oslo"))
                    let expected = HTTPErrors.HTTPClientError.gone
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let client = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task { try await forecast(for: city, from: client) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: .gone)

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    await #expect(throws: expected) { try await awaitSending() }
                }
            }
        }
    }
}
