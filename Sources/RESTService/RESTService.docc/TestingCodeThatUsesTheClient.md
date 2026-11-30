# Testing code that uses the client

Test a service built on RESTService with a mock client, or with the real client over a stubbed
session, and control the waits with a test clock.

## Overview

A test of code that resolves the client runs inside DependencyInjection's `withTestContainer`, so
its registrations are its own and tests run in parallel. Resolving a factory the test container
has no registration for is a fatal error, so each test registers what its code resolves, or opts a
factory into its production resolver with `useProduction()`.

There are two ways to replace the network. A mock client answers each request with the output or
error the test gives it, which suits a test of how a service reads responses. The real client
over a stubbed session runs everything the client does (request modifiers, default header fields,
status errors and operators) and stubs only the transport.

The examples test the GitHub service of <doc:BuildingAService>. Their file imports `Foundation`,
`Logging` (swift-log), `Mockable`, `RESTService`, `Synchronization`, `Testing` and
`AfluentTesting`.

### Mocking the client

``RESTService/RESTService`` is `@Mockable`, so debug builds of RESTService have a
`MockRESTService`. Add Mockable's `Mockable` product to the test target for `given` and `verify`.
Register the mock on ``DependencyInjection/Container/RESTService`` for every configuration with
`register { _ in mock }`, and stub ``RESTService/request(_:method:body:requestModifier:)``
alone: ``RESTService/get(_:requestModifier:)``, ``RESTService/post(_:body:requestModifier:)`` and the other named methods call it.
`willProduce` builds new work for each call, so a call that is cancelled leaves the next one
working. The mock's response carries the `Content-Type` a real one would, as the service's `decode`
reads it.

```swift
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
```

The mock never runs the request modifier, so a test of what a modifier sets resolves the real
client instead. A mock answers with an error status by throwing one made with
``HTTPClientError/init(request:response:data:)`` or ``HTTPServerError/init(request:response:data:)``,
which carries its request, response and body as a real one does. Its status alone decides
equality, so `#expect(throws: HTTPClientError.notFound)` matches it, and
``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
waits out the `Retry-After` of a 429 made this way.

```swift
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
```

### Stubbing the network

To run the real client, give it a `URLSession` whose configuration lists a `URLProtocol` subclass
that answers requests itself. RESTService ships no stub, so the test target holds its own, such as
this one, which answers by URL. Its responses are shared by every test in the process, so give
each test URLs of its own.

```swift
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
```

A request no stub matches fails with `URLError(.resourceUnavailable)`, which the client throws as
``RESTServiceError/transportFailed(_:request:)``. To test a transport failure on purpose, fail a request
with the `URLError` the test needs, such as `URLError(.notConnectedToInternet)`.

### Resolving the real client

With `Container.RESTService.useProduction()`, the factory builds the real client inside the test
container. Its other dependencies need registrations too:

- ``DependencyInjection/Container/RESTServiceLogger``, which every client resolves when it is
  built. A logger with swift-log's `SwiftLogNoOpLogHandler` keeps the test quiet, and one with a
  `LogHandler` that records lets a test read the records.
- ``DependencyInjection/Container/RESTServiceClock``, which `respondToRateLimiting` resolves when it
  is applied. An `ImmediateClock` from swift-clocks finishes every wait at once.

Every one of them can opt into production with `useProduction()` instead.

```swift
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
```

`RepositoryList` resolves the service with `@Injected`, so it is made inside the test container,
after the registrations, and so is every object that resolves a dependency when it is made.

### Waiting on a test clock

A test of a wait registers a `TestClock` from swift-clocks on
``DependencyInjection/Container/RESTServiceClock``, starts the work in a task, waits until the
clock holds a sleep, then advances it past the `Retry-After`. Nothing is sent again until it
does. A `Retry-After` date is measured from the stubbed response's `Date` field, so a test of one
gives the response both, and the wait is the time between them. AfluentTesting's `wait(until:timeout:)` polls on the real clock, so it never waits on the
test clock it checks; add Afluent's `AfluentTesting` product to the test target for it.

```swift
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
```

The work runs in a `Task` started inside the test container, and the test awaits it before the
block ends, so every resolution it makes happens in that container.
