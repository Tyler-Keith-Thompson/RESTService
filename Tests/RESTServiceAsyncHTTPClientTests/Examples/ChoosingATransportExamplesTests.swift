// The AsyncHTTPClient examples of the "Choosing a transport" article, verbatim, so the article
// cannot drift from the code.

import AsyncHTTPClient
import DependencyInjection
import Foundation
import Logging
import Mockable
import RESTServiceAsyncHTTPClient
import Testing
import URLMacro

// Choosing a transport, Configuring an HTTPClient: from here to the end of `WeatherAPI`.
/// The weather API's client, over an HTTP client of its own that gives up on a connection after
/// 5 seconds and on a response after 30 seconds without a byte, and follows at most 3 redirects.
struct WeatherAPI {
    static let baseURL = #URL("https://api.weather.example/v1/")

    private let httpClient: HTTPClient
    private let configuration: RESTServiceConfiguration

    init() {
        var httpConfiguration = HTTPClient.Configuration()
        httpConfiguration.timeout = HTTPClient.Configuration.Timeout(connect: .seconds(5), read: .seconds(30))
        httpConfiguration.redirectConfiguration = .disallow
        httpClient = HTTPClient(configuration: httpConfiguration)
        configuration = RESTServiceConfiguration(baseURL: Self.baseURL, httpClient: httpClient, maximumRedirects: 3)
    }

    /// A client that sends over the HTTP client.
    var restService: any RESTService {
        Container.RESTService(configuration)
    }

    /// Shuts the HTTP client down, once the server sends no more requests.
    func shutdown() async throws {
        try await httpClient.shutdown()
    }
}

@Suite("Article examples: choosing a transport, over AsyncHTTPClient", .timeLimit(.minutes(1)))
struct ChoosingATransportExamplesTests {
    @Test("The weather API sends relative URLs to its base URL through the transport registered on RESTServiceAsyncHTTPClientTransport")
    func weatherAPISendsThroughRegisteredTransport() async throws {
        try await withTestContainer {
            let url = #URL("https://api.weather.example/v1/forecast/oslo")
            let expected = Data("sunny".utf8)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: expected, response: HTTPResponse(status: .ok), url: url))
            Container.RESTServiceAsyncHTTPClientTransport.register { { _, _ in transport } }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = WeatherAPI()

            let actual: Data
            // An HTTPClient released before it is shut down traps, so it is shut down on every path.
            do {
                actual = try await sut.restService.get(#URL("forecast/oslo")).execute().data
            } catch {
                try await sut.shutdown()
                throw error
            }
            try await sut.shutdown()

            #expect(actual == expected)
            verify(transport).send(.matching { $0.path == "/v1/forecast/oslo" }, body: .value(nil)).called(.once)
        }
    }
}
