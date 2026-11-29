import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Mockable
import RESTService
import Testing

/// A small consumer of the client, as a service built on it would be: it resolves the client from
/// its factory when it is made, reads greetings as text and posts new ones.
private struct GreetingClient {
    @ConstructorInjected(Container.RESTService) var restService: any RESTService

    func greeting(at url: URL) async throws -> String {
        let response = try await restService.get(url).execute()
        return String(decoding: response.body, as: UTF8.self)
    }

    func send(_ greeting: String, to url: URL) async throws -> HTTPResponse.Status {
        try await restService.post(url, body: Data(greeting.utf8)).execute().httpResponse.status
    }
}

@Suite("RESTService: mocked", .timeLimit(.minutes(1)))
struct RESTServiceMockTests {
    @Test("A MockRESTService registered on the factory replaces the client in a consumer, its get reaching the mock's request")
    func mockReplacesClient() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/greeting"))
            let expected: String = "Hello"
            let response = Response(body: Data(expected.utf8), httpResponse: HTTPResponse(status: .ok))
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { response }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { mock }
            // Made after the registration, since it resolves the client when it is made.
            let sut = GreetingClient()

            let actual = try await sut.greeting(at: url)

            #expect(actual == expected)
            verify(mock).request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any).called(.once)
        }
    }

    @Test("A consumer's post reaches the mock's request with its method and body")
    func postReachesMock() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/greetings"))
            let greeting: String = "Hello"
            let expectedBody = Data(greeting.utf8)
            let expected = HTTPResponse.Status.created
            let response = Response(body: Data(), httpResponse: HTTPResponse(status: expected))
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.post), body: .value(expectedBody), requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { response }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { mock }
            let sut = GreetingClient()

            let actual = try await sut.send(greeting, to: url)

            #expect(actual == expected)
            verify(mock).request(.value(url), method: .value(.post), body: .value(expectedBody), requestModifier: .any).called(.once)
        }
    }
}
