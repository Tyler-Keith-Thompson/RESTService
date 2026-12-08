// The examples of the "Sending over AsyncHTTPClient" article, verbatim, so the article cannot
// drift from the code. Its scoped import of RESTService's HTTPClientError is
// RESTServiceAsyncHTTPClientClientTests.swift's.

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
}
