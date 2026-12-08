# Testing code that uses the client

Test a service built on RESTService with a mock client, or with the real client over a mock
transport, and control the waits with a test clock.

## Overview

A test of code that resolves the client runs inside DependencyInjection's `withTestContainer`, so
its registrations are its own and tests run in parallel. Resolving a factory the test container
has no registration for is a fatal error, so each test registers what its code resolves, or opts a
factory into its production resolver with `useProduction()`.

There are two ways to replace the network. A mock client answers each request with the output or
error the test gives it, which suits a test of how a service reads responses. The real client
over a mock transport runs everything the client does (request modifiers, default header fields,
status errors and operators) and replaces only the transport.

The examples test the GitHub service of <doc:BuildingAService>, whose transport comes from a
`gitHubTransport` factory. Their file imports `Foundation`, `Logging` (swift-log), `Mockable`,
`RESTServiceURLSession`, `Testing` and `AfluentTesting`.

### Mocking the client

``RESTService/RESTService`` is `@Mockable`, so debug builds of RESTService have a
`MockRESTService`. Add Mockable's `Mockable` product to the test target for `given` and `verify`.
Register the mock on ``DependencyInjection/Container/RESTService`` for every configuration with
`register { _ in mock }`, and stub ``RESTService/request(_:method:body:requestModifier:)``
alone: ``RESTService/get(_:requestModifier:)``, ``RESTService/post(_:body:requestModifier:)`` and the other named methods call it.
`willProduce` builds new work for each call, so a call that is cancelled leaves the next one
working. The mock's response carries the `Content-Type` a real one would, as the service's `decode`
reads it. The service still builds its configuration, which resolves `gitHubTransport`, so the
test registers a transport there too, which the mock client never calls. A service whose
configuration is made with `session:` or `httpClient:` registers a maker on
`Container.RESTServiceURLSessionTransport` or `Container.RESTServiceAsyncHTTPClientTransport`
instead, such as `register { { _ in MockRESTServiceTransport() } }`: that configuration resolves
the maker as it is made and calls it only on its first request, which a mock client never sends.

```swift
@Test("A repository decodes from GitHub's JSON")
func decodesRepository() async throws {
    try await withTestContainer {
        let url = #URL("https://api.github.com/repos/apple/swift")
        let body = Data(#"{"name":"swift","stargazers_count":70000}"#.utf8)
        let expected = Repository(name: "swift", stargazersCount: 70000)
        let mock = MockRESTService()
        given(mock)
            .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
            .willProduce { _, _, _, _ in
                DeferredTask { RESTServiceResponse(data: body, response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), url: url) }.eraseToAnyUnitOfWork()
            }
        Container.RESTService.register { _ in mock }
        Container.gitHubTransport.register { MockRESTServiceTransport() }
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
``HTTPClientError/init(request:response:data:url:)`` or
``HTTPServerError/init(request:response:data:url:)``, which carries its request, response, body
and URL as a real one does. Its status alone decides equality, so
`#expect(throws: HTTPClientError.notFound)` matches it, and
``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
waits out the `Retry-After` of a 429 made this way.

```swift
@Test("A missing repository throws HTTPClientError.notFound")
func missingRepositoryThrows() async throws {
    try await withTestContainer {
        let url = #URL("https://api.github.com/repos/apple/nothing")
        let notFound = try HTTPClientError(
            request: HTTPRequest(method: .get, url: url),
            response: HTTPResponse(status: .notFound),
            data: Data(#"{"message":"Not Found"}"#.utf8),
            url: url
        )
        let mock = MockRESTService()
        given(mock)
            .request(.value(url), method: .value(.get), body: .value(nil), requestModifier: .any)
            .willProduce { _, _, _, _ in
                DeferredTask { throw notFound }.eraseToAnyUnitOfWork()
            }
        Container.RESTService.register { _ in mock }
        Container.gitHubTransport.register { MockRESTServiceTransport() }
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

### Mocking the transport

To run the real client, give it a mock transport. ``RESTServiceTransport`` is `@Mockable`, so
debug builds of RESTService have a `MockRESTServiceTransport`. Stub
``RESTServiceTransport/send(_:body:)``: it receives the request as the client sends it, after the
base URL, the default header fields, the `User-Agent` and the request modifier, and returns a
``RESTServiceResponse`` whatever its status. The client throws ``HTTPClientError`` or
``HTTPServerError`` for a 4xx or 5xx, as it does for a real transport's. Stubs for the same
request answer in order, the last one answering every request after it, and `.matching` tells
requests apart by their path, method or fields.

To test a transport failure, throw a ``TransportFailure``, such as ``TransportFailure/notSent``.
The client throws it as ``RESTServiceError/transportFailed(_:request:)``, carrying the request
that failed:

```swift
@Test("A repository read while offline throws transportFailed(.notSent), carrying the request")
func offlineThrowsNotSent() async throws {
    await withTestContainer {
        let sent = HTTPRequest(
            method: .get,
            scheme: "https",
            authority: "api.github.com",
            path: "/repos/apple/swift",
            headerFields: [.accept: "application/vnd.github+json", .userAgent: "RESTService"]
        )
        let transport = MockRESTServiceTransport()
        given(transport)
            .send(.any, body: .any)
            .willThrow(TransportFailure.notSent)
        Container.gitHubTransport.register { transport }
        Container.gitHubAuthorization.register { nil }
        Container.gitHubService.useProduction()
        Container.RESTService.useProduction()
        Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
        let sut = Container.gitHubService()

        func execute() async throws {
            _ = try await sut.repository(owner: "apple", name: "swift").execute()
        }

        await #expect(throws: RESTServiceError.transportFailed(.notSent, request: sent)) { try await execute() }
    }
}
```

### Resolving the real client

With `Container.RESTService.useProduction()`, the factory builds the real client inside the test
container. Its other dependencies need registrations too:

- ``DependencyInjection/Container/RESTServiceLogger``, which every client resolves when it is
  built. A logger with swift-log's `SwiftLogNoOpLogHandler` keeps the test quiet, and one with a
  `LogHandler` that records lets a test read the records.
- ``DependencyInjection/Container/RESTServiceClock``, which `respondToRateLimiting` resolves when it
  is applied. An `ImmediateClock` from swift-clocks finishes every wait at once.
- The transport factory the configuration reads, here `gitHubTransport`. A
  `MockRESTServiceTransport` registered on it answers the client's requests.

Each can opt into production with `useProduction()` instead. For the transport, that sends real
requests.

```swift
@Test("The list follows the Link field's next page until there is none")
func listFollowsPages() async throws {
    try await withTestContainer {
        let first = #URL("https://api.github.com/users/octocat/repos")
        let second = #URL("https://api.github.com/users/octocat/repos?page=2")
        let transport = MockRESTServiceTransport()
        given(transport)
            .send(.matching { $0.path == "/users/octocat/repos" }, body: .any)
            .willReturn(RESTServiceResponse(
                data: Data(#"[{"name":"one","stargazers_count":1}]"#.utf8),
                response: HTTPResponse(status: .ok, headerFields: [
                    .contentType: "application/json",
                    WebLinks.fieldName: #"<https://api.github.com/users/octocat/repos?page=2>; rel="next""#,
                ]),
                url: first
            ))
            .send(.matching { $0.path == "/users/octocat/repos?page=2" }, body: .any)
            .willReturn(RESTServiceResponse(
                data: Data(#"[{"name":"two","stargazers_count":2}]"#.utf8),
                response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                url: second
            ))
        Container.gitHubTransport.register { transport }
        Container.gitHubAuthorization.register { nil }
        Container.gitHubService.useProduction()
        Container.RESTService.useProduction()
        Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
        Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
        let expected = [Repository(name: "one", stargazersCount: 1), Repository(name: "two", stargazersCount: 2)]
        let sut = RepositoryList()

        let actual = try await sut.repositories(of: "octocat")

        #expect(actual == expected)
        verify(transport).send(.any, body: .value(nil)).called(2)
    }
}
```

`RepositoryList` resolves the service with `@Injected`, so it is made inside the test container,
after the registrations, and so is every object that resolves a dependency when it is made.

To run the real URLSession transport instead, register `gitHubTransport` as a transport over a
stubbed session, and call `Container.RESTServiceURLSessionTransport.useProduction()`, since
`gitHubTransport` builds its transport with that factory's maker. A configuration made with
`session:` resolves the maker as it is made, in the container current then, so a test of a
service built that way makes the same call in that container before the configuration is made. A
stubbed session's configuration lists a `URLProtocol`
subclass that answers requests, as
[Sending over a URLSession](https://tyler-keith-thompson.github.io/RESTService/documentation/restserviceurlsession/sendingoverurlsession)
describes.

### Waiting on a test clock

A test of a wait registers a `TestClock` from swift-clocks on
``DependencyInjection/Container/RESTServiceClock``, starts the work in a task, waits until the
clock holds a sleep, then advances it past the `Retry-After`. Nothing is sent again until it
does. A `Retry-After` date is measured from the response's `Date` field, so a test of one
gives the response both, and the wait is the time between them. AfluentTesting's `wait(until:timeout:)` polls on the real clock, so it never waits on the
test clock it checks; add Afluent's `AfluentTesting` product to the test target for it.

```swift
@Test("A 429 is sent again once the clock passes its Retry-After")
func waitsOutRetryAfter() async throws {
    try await withTestContainer {
        let url = #URL("https://api.github.com/users/octocat/repos")
        let transport = MockRESTServiceTransport()
        given(transport)
            .send(.any, body: .any)
            .willReturn(RESTServiceResponse(data: Data(), response: HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: "30"]), url: url))
            .send(.any, body: .any)
            .willReturn(RESTServiceResponse(
                data: Data(#"[{"name":"one","stargazers_count":1}]"#.utf8),
                response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                url: url
            ))
        let clock = TestClock()
        Container.gitHubTransport.register { transport }
        Container.gitHubAuthorization.register { nil }
        Container.gitHubService.useProduction()
        Container.RESTService.useProduction()
        Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
        Container.RESTServiceClock.register { AnyClock(clock) }
        let expected = [Repository(name: "one", stargazersCount: 1)]
        let sut = Container.gitHubService()
        let listing = Task { try await sut.repositories(of: "octocat").reduce([], +) }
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
