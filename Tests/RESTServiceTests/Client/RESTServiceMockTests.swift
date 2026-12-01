import Afluent
import Clocks
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTService
import Synchronization
import Testing
import URLMacro

/// A small consumer of the client, as a service built on it would be: it resolves the client from
/// its factory with a configuration of its own when it is made, reads greetings as text and posts
/// new ones.
private struct GreetingClient {
    let restService: any RESTService

    init(configuration: RESTServiceConfiguration) {
        restService = Container.RESTService(configuration)
    }

    func greeting(at url: URL) async throws -> String {
        let response = try await restService.get(url).execute()
        return String(decoding: response.data, as: UTF8.self)
    }

    func send(_ greeting: String, to url: URL) async throws -> HTTPResponse.Status {
        try await restService.post(url, body: Data(greeting.utf8)).execute().response.status
    }
}

@Suite("RESTService: mocked", .timeLimit(.minutes(1)))
struct RESTServiceMockTests {
    @Test("A MockRESTService registered on the factory replaces the client in a consumer, its get reaching the mock's request")
    func mockReplacesClient() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/greeting")
            let expected: String = "Hello"
            let response = RESTServiceResponse(data: Data(expected.utf8), response: HTTPResponse(status: .ok), url: url)
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { response }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { _ in mock }
            // Made after the registration, since it resolves the client when it is made.
            let sut = GreetingClient(configuration: RESTServiceConfiguration(transport: MockRESTServiceTransport()))

            let actual = try await sut.greeting(at: url)

            #expect(actual == expected)
            verify(mock).request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any).called(.once)
        }
    }

    @Test("A consumer's post reaches the mock's request with its method and body")
    func postReachesMock() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/greetings")
            let greeting: String = "Hello"
            let expectedBody = Data(greeting.utf8)
            let expected = HTTPResponse.Status.created
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: expected), url: url)
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.post), body: .value(expectedBody), requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { response }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { _ in mock }
            let sut = GreetingClient(configuration: RESTServiceConfiguration(transport: MockRESTServiceTransport()))

            let actual = try await sut.send(greeting, to: url)

            #expect(actual == expected)
            verify(mock).request(.value(url), method: .value(.post), body: .value(expectedBody), requestModifier: .any).called(.once)
        }
    }

    @Test("The factory hands a registration the configuration the consumer resolves the client with")
    func registrationReceivesConfiguration() {
        withTestContainer {
            let expectedBaseURL = #URL("https://greetings.example.com/")
            let expectedHeaderFields: HTTPFields = [.accept: "text/plain"]
            let expectedTransport = MockRESTServiceTransport()
            let expectedCount: Int = 1
            let received = Mutex<[RESTServiceConfiguration]>([])
            Container.RESTService.register { configuration in
                received.withLock { $0.append(configuration) }
                return MockRESTService()
            }

            _ = GreetingClient(configuration: RESTServiceConfiguration(baseURL: expectedBaseURL, headerFields: expectedHeaderFields, transport: expectedTransport))

            let actual = received.withLock { $0 }
            #expect(actual.count == expectedCount)
            #expect(actual.first?.baseURL == expectedBaseURL)
            #expect(actual.first?.headerFields == expectedHeaderFields)
            #expect(actual.first?.transport as? MockRESTServiceTransport === expectedTransport)
        }
    }

    @Test("A mock throwing a 429 made with its request, response and Retry-After is retried by respondToRateLimiting, as a real one is")
    func mockThrowsRetriableRateLimit() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/greeting")
            let expected: String = "Hello"
            let expectedRuns: Int = 2
            let rateLimited = try HTTPClientError(
                request: HTTPRequest(method: .get, url: url),
                response: HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"]),
                data: Data("slow down".utf8),
                url: url
            )
            let response = RESTServiceResponse(data: Data(expected.utf8), response: HTTPResponse(status: .ok), url: url)
            let runs = Mutex(0)
            let mock = MockRESTService()
            // The operator retries by running the same work again, so the work answers 429 on its
            // first run and the greeting after.
            given(mock)
                .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
                .willProduce { _, _, _, _ in
                    DeferredTask {
                        let run = runs.withLock { runs in
                            runs += 1
                            return runs
                        }
                        guard run > 1 else { throw rateLimited }
                        return response
                    }
                    .eraseToAnyUnitOfWork()
                }
            Container.RESTService.register { _ in mock }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: MockRESTServiceTransport()))

            let actual = try await sut.get(url)
                .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
                .execute()

            let actualGreeting = String(decoding: actual.data, as: UTF8.self)
            let actualRuns = runs.withLock { $0 }
            #expect(actualGreeting == expected)
            #expect(actualRuns == expectedRuns)
            verify(mock).request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any).called(.once)
        }
    }

    @Test("A consumer's streamRequest reaches the mock's streamRequest, whose stubbed work gives the consumer's output")
    func mockAnswersStreamRequest() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            let expected: Int = 42
            // The consumer's type names the work's output, which the mock is stubbed for.
            let anyCountingConsumer: Parameter<(RESTServiceStreamedResponse) async throws -> Int> = .any
            let mock = MockRESTService()
            given(mock)
                .streamRequest(.value(url), method: .value(.get), body: .any, requestModifier: .any, consumingResponse: anyCountingConsumer)
                .willProduce { _, _, _, _, _ in DeferredTask { expected }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { _ in mock }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: MockRESTServiceTransport()))

            let actual = try await sut.streamRequest(url) { streamed in
                var count = 0
                for try await chunk in streamed.body {
                    count += chunk.count
                }
                return count
            }
            .execute()

            #expect(actual == expected)
            verify(mock).streamRequest(.value(url), method: .value(.get), body: .any, requestModifier: .any, consumingResponse: anyCountingConsumer).called(.once)
        }
    }

    @Test("A consumer's upload reaches the mock's upload, with no file to read")
    func mockAnswersUpload() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/photos")
            // No file is here: the mock answers without reading one.
            let file = URL(fileURLWithPath: "/nonexistent/photo.jpg")
            let expected = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .created), url: url)
            let mock = MockRESTService()
            given(mock)
                .upload(.value(url), method: .value(.put), fromFile: .value(file), requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { expected }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { _ in mock }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: MockRESTServiceTransport()))

            let actual = try await sut.upload(url, method: .put, fromFile: file).execute()

            #expect(actual == expected)
            verify(mock).upload(.value(url), method: .value(.put), fromFile: .value(file), requestModifier: .any).called(.once)
        }
    }

    @Test("A consumer's download reaches the mock's download, with no file written")
    func mockAnswersDownload() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/export")
            // No directory is here: the mock answers without writing a file.
            let destination = URL(fileURLWithPath: "/nonexistent/export.csv")
            let expected = RESTServiceDownloadResponse(response: HTTPResponse(status: .ok), url: url, fileURL: destination)
            let mock = MockRESTService()
            given(mock)
                .download(.value(url), method: .value(.get), to: .value(destination), requestModifier: .any)
                .willProduce { _, _, _, _ in DeferredTask { expected }.eraseToAnyUnitOfWork() }
            Container.RESTService.register { _ in mock }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: MockRESTServiceTransport()))

            let actual = try await sut.download(url, to: destination).execute()

            #expect(actual == expected)
            verify(mock).download(.value(url), method: .value(.get), to: .value(destination), requestModifier: .any).called(.once)
        }
    }
}
