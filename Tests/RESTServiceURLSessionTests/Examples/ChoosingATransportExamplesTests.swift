// The URLSession examples of the "Choosing a transport" article, verbatim, so the article cannot
// drift from the code.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import Mockable
import RESTServiceURLSession
import Testing
import URLMacro

// Choosing a transport, Configuring a URLSession: from here to the end of the extension.
extension Container {
    /// The session weather requests go over, giving up on a response after 10 seconds without a
    /// byte, and on any request after a minute.
    static let weatherSession = Factory(scope: .cached) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }
}

// Choosing a transport, Configuring a URLSession: from here to the end of `weatherClient()`.
/// A client for the weather API, over the weather session.
func weatherClient() -> any RESTService {
    Container.RESTService(RESTServiceConfiguration(baseURL: #URL("https://api.weather.example/v1/"), session: Container.weatherSession()))
}

@Suite("Article examples: choosing a transport, over a URLSession", .timeLimit(.minutes(1)))
struct ChoosingATransportExamplesTests {
    @Test("The weather session gives up after 10 seconds without a byte, and after a minute in all")
    func weatherSessionTimesOut() {
        withTestContainer {
            let expectedRequestTimeout: TimeInterval = 10
            let expectedResourceTimeout: TimeInterval = 60
            Container.weatherSession.useProduction()

            let sut = Container.weatherSession()

            #expect(sut.configuration.timeoutIntervalForRequest == expectedRequestTimeout)
            #expect(sut.configuration.timeoutIntervalForResource == expectedResourceTimeout)
        }
    }

    @Test("The weather client sends over the transport resolved for the weather session")
    func weatherClientSendsOverWeatherSession() async throws {
        try await withTestContainer {
            let url = #URL("https://api.weather.example/v1/forecast/oslo")
            Container.weatherSession.useProduction()
            let weatherSession = Container.weatherSession()
            let expected = MockRESTServiceTransport()
            let other = MockRESTServiceTransport()
            given(expected)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url))
            Container.RESTServiceURLSessionTransport.register {
                { session in session === weatherSession ? expected : other }
            }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = weatherClient()

            _ = try await sut.get(url).execute()

            verify(expected).send(.any, body: .any).called(.once)
            verify(other).send(.any, body: .any).called(.never)
        }
    }

    // Choosing a transport, Replacing the transport in tests: from here to the end of
    // `weatherClientSendsToItsAPI()`.
    @Test("The weather client sends to the weather API")
    func weatherClientSendsToItsAPI() async throws {
        try await withTestContainer {
            let url = #URL("https://api.weather.example/v1/forecast/oslo")
            let expected = Data("sunny".utf8)
            let transport = MockRESTServiceTransport()
            given(transport)
                .send(.any, body: .any)
                .willReturn(RESTServiceResponse(data: expected, response: HTTPResponse(status: .ok), url: url))
            Container.RESTServiceURLSessionTransport.register { { _ in transport } }
            Container.weatherSession.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = weatherClient()

            let actual = try await sut.get(#URL("forecast/oslo")).execute()

            #expect(actual.data == expected)
            verify(transport).send(.matching { $0.path == "/v1/forecast/oslo" }, body: .value(nil)).called(.once)
        }
    }
}
