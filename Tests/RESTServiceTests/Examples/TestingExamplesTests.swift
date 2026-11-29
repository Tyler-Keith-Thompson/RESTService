// The examples of the "Testing code that uses the client" article, verbatim, so the article cannot
// drift from the code. They test the GitHub service of the "Building a service with its own
// configuration" article, in BuildingAServiceExamplesTests.swift.

import AfluentTesting
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import Mockable
import RESTService
import Synchronization
import Testing

// Testing code that uses the client, Stubbing the network: from here to the end of
// `StubURLProtocol`.
/// Answers every request from canned responses, by URL, and makes no real request.
final class StubURLProtocol: URLProtocol {
    struct Response: Sendable {
        var status: Int = 200
        var headerFields: [String: String] = [:]
        var body = Data()
    }

    private static let responses = Mutex<[URL: [Response]]>([:])

    /// Answers requests for `url` with `responses` in order, the last one answering every request
    /// after it.
    static func stub(_ url: URL, with responses: Response...) {
        self.responses.withLock { $0[url] = responses }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let response = Self.next(for: url),
              let httpResponse = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headerFields)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func next(for url: URL) -> Response? {
        responses.withLock { responses in
            guard let queued = responses[url], let first = queued.first else { return nil }
            if queued.count > 1 { responses[url] = Array(queued.dropFirst()) }
            return first
        }
    }
}

@Suite("Article examples: testing code that uses the client", .timeLimit(.minutes(1)))
struct TestingExamplesTests {
    // Testing code that uses the client, Mocking the client: from here to the end of
    // `decodesRepository()`.
    @Test("A repository decodes from GitHub's JSON")
    func decodesRepository() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.github.com/repos/apple/swift"))
            let body = Data(#"{"name":"swift","stargazers_count":70000}"#.utf8)
            let expected = Repository(name: "swift", stargazersCount: 70000)
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
                .willProduce { _, _, _, _ in
                    DeferredTask { (data: body, response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"])) }.eraseToAnyUnitOfWork()
                }
            Container.RESTService.register { _ in mock }
            Container.gitHubSession.register { URLSession(configuration: .ephemeral) }
            Container.gitHubAuthorization.register { nil }
            Container.gitHubService.useProduction()
            let sut = Container.gitHubService()

            let actual = try await sut.repository(owner: "apple", name: "swift").execute()

            #expect(actual == expected)
            verify(mock).request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any).called(.once)
        }
    }

    // Testing code that uses the client, Mocking the client: from here to the end of
    // `missingRepositoryThrows()`.
    @Test("A missing repository throws HTTPClientError.notFound")
    func missingRepositoryThrows() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.github.com/repos/apple/nothing"))
            let notFound = try HTTPClientError(
                request: HTTPRequest(method: .get, url: url),
                response: HTTPResponse(status: .notFound),
                data: Data(#"{"message":"Not Found"}"#.utf8)
            )
            let mock = MockRESTService()
            given(mock)
                .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
                .willProduce { _, _, _, _ in
                    DeferredTask { throw notFound }.eraseToAnyUnitOfWork()
                }
            Container.RESTService.register { _ in mock }
            Container.gitHubSession.register { URLSession(configuration: .ephemeral) }
            Container.gitHubAuthorization.register { nil }
            Container.gitHubService.useProduction()
            let sut = Container.gitHubService()

            func execute() async throws {
                _ = try await sut.repository(owner: "apple", name: "nothing").execute()
            }

            await #expect(throws: HTTPClientError.notFound) { try await execute() }
        }
    }

    // Testing code that uses the client, Resolving the real client: from here to the end of
    // `listFollowsPages()`.
    @Test("The list follows the Link field's next page until there is none")
    func listFollowsPages() async throws {
        try await withTestContainer {
            let first = try #require(URL(string: "https://api.github.com/users/stubbed-pages/repos"))
            let second = try #require(URL(string: "https://api.github.com/users/stubbed-pages/repos?page=2"))
            StubURLProtocol.stub(first, with: .init(
                headerFields: ["Content-Type": "application/json", "Link": #"<https://api.github.com/users/stubbed-pages/repos?page=2>; rel="next""#],
                body: Data(#"[{"name":"one","stargazers_count":1}]"#.utf8)
            ))
            StubURLProtocol.stub(second, with: .init(headerFields: ["Content-Type": "application/json"], body: Data(#"[{"name":"two","stargazers_count":2}]"#.utf8)))
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubURLProtocol.self]
            let session = URLSession(configuration: configuration)
            Container.gitHubSession.register { session }
            Container.gitHubAuthorization.register { nil }
            Container.gitHubService.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            let expected = [Repository(name: "one", stargazersCount: 1), Repository(name: "two", stargazersCount: 2)]
            let sut = RepositoryList()

            let actual = try await sut.repositories(of: "stubbed-pages")

            #expect(actual == expected)
        }
    }

    // Testing code that uses the client, Waiting on a test clock: from here to the end of
    // `waitsOutRetryAfter()`.
    @Test("A 429 is sent again once the clock passes its Retry-After")
    func waitsOutRetryAfter() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.github.com/users/rate-limited/repos"))
            StubURLProtocol.stub(
                url,
                with: .init(status: 429, headerFields: ["Retry-After": "30"]),
                .init(headerFields: ["Content-Type": "application/json"], body: Data(#"[{"name":"one","stargazers_count":1}]"#.utf8))
            )
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubURLProtocol.self]
            let session = URLSession(configuration: configuration)
            let clock = TestClock()
            Container.gitHubSession.register { session }
            Container.gitHubAuthorization.register { nil }
            Container.gitHubService.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(clock) }
            let expected = [Repository(name: "one", stargazersCount: 1)]
            let sut = Container.gitHubService()
            let listing = Task { try await sut.repositories(of: "rate-limited").reduce([], +) }
            // The wait has begun once the clock holds a sleep.
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(30))
            let actual = try await listing.value

            #expect(actual == expected)
        }
    }
}
