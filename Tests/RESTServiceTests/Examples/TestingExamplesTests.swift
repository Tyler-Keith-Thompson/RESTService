// The examples of the "Testing code that uses the client" article, verbatim, so the article cannot
// drift from the code. They test the GitHub service of the "Building a service with its own
// configuration" article, in BuildingAServiceExamplesTests.swift.

import AfluentTesting
import Foundation
import Logging
import Mockable
import RESTService
import Testing
import URLMacro

@Suite("Article examples: testing code that uses the client", .timeLimit(.minutes(1)))
struct TestingExamplesTests {
    // Testing code that uses the client, Mocking the client: from here to the end of
    // `decodesRepository()`.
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

    // Testing code that uses the client, Mocking the client: from here to the end of
    // `missingRepositoryThrows()`.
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

    // Testing code that uses the client, Resolving the real client: from here to the end of
    // `listFollowsPages()`.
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

    // Testing code that uses the client, Waiting on a test clock: from here to the end of
    // `waitsOutRetryAfter()`.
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

    // Testing code that uses the client, Mocking the transport: from here to the end of
    // `offlineThrowsNotSent()`.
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
}
