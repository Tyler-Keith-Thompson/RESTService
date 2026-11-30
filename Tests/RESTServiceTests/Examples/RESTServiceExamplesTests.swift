// The examples of the landing page (RESTService.docc/RESTService.md) that compile on their own,
// verbatim, so the page cannot drift from the code.

import Foundation
import Mockable
import RESTService
import Testing

// A service with its own configuration: from here to the end of `ForecastService`.
/// The forecasts of a weather API.
struct ForecastService {
    // A literal that parses, so the unwrap can't fail.
    static let api = URL(string: "https://api.weather.example/v1/")!

    @ConstructorInjected(Container.RESTService, RESTServiceConfiguration(baseURL: Self.api))
    var restService: any RESTService
}

@Suite("Article examples: the landing page", .timeLimit(.minutes(1)))
struct RESTServiceExamplesTests {
    @Test("ForecastService resolves its client with the configuration it passes after the factory")
    func forecastServiceResolvesWithConfiguration() {
        withTestContainer {
            let expectedConfiguration = RESTServiceConfiguration(baseURL: ForecastService.api)
            let expected = MockRESTService()
            let other = MockRESTService()
            Container.RESTService.register { configuration in
                configuration == expectedConfiguration ? expected : other
            }

            let sut = ForecastService()

            let actual = sut.restService as? MockRESTService
            #expect(actual === expected)
        }
    }
}
