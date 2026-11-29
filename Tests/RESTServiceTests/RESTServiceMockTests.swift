import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Mockable
import RESTService
import Testing

/// A small consumer of the client, as a service built on it would be: it resolves the client from
/// its factory when it is made, and reads the body as text.
private struct GreetingClient {
    @ConstructorInjected(Container.RESTService) var restService: any RESTService

    func greeting(at url: URL) async throws -> String {
        let response = try await restService.get(url).execute()
        return String(decoding: response.body, as: UTF8.self)
    }
}

@Suite("RESTService: mocked", .timeLimit(.minutes(1)))
struct RESTServiceMockTests {
    @Test("A MockRESTService registered on the factory replaces the client in a consumer")
    func mockReplacesClient() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/greeting"))
            let expected: String = "Hello"
            let response = Response(body: Data(expected.utf8), httpResponse: HTTPResponse(status: .ok))
            let mock = MockRESTService()
            given(mock)
                .get(.value(url), requestModifier: .any)
                .willProduce { _, _ in DeferredTask { response }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { mock }
            // Made after the registration, since it resolves the client when it is made.
            let sut = GreetingClient()

            let actual = try await sut.greeting(at: url)

            #expect(actual == expected)
            verify(mock).get(.value(url), requestModifier: .any).called(.once)
        }
    }
}
