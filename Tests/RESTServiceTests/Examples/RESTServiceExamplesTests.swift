// The examples of the landing page (RESTService.docc/RESTService.md) that compile on their own,
// verbatim, so the page cannot drift from the code.

import Foundation
import Mockable
import RESTService
import RESTServiceURLSession
import Testing
import URLMacro

// A service with its own configuration: from here to the end of `ForecastService`.
/// The forecasts of a weather API.
struct ForecastService {
    static let api = #URL("https://api.weather.example/v1/")

    @ConstructorInjected(Container.RESTService, RESTServiceConfiguration(baseURL: Self.api))
    var restService: any RESTService
}

@Suite("Article examples: the landing page", .timeLimit(.minutes(1)))
struct RESTServiceExamplesTests {
    @Test("ForecastService resolves its client with the configuration it passes after the factory")
    func forecastServiceResolvesWithConfiguration() {
        withTestContainer {
            let expectedBaseURL = ForecastService.api
            let expected = MockRESTService()
            let other = MockRESTService()
            Container.RESTServiceURLSessionTransport.register { { _ in MockRESTServiceTransport() } }
            Container.RESTService.register { configuration in
                configuration.baseURL == expectedBaseURL ? expected : other
            }

            let sut = ForecastService()

            let actual = sut.restService as? MockRESTService
            #expect(actual === expected)
        }
    }
}
