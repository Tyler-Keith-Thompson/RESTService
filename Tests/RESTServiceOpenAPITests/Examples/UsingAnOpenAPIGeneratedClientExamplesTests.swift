// The examples of RESTServiceOpenAPI's landing page and its "Using an OpenAPI-generated client"
// article, verbatim, so the docs cannot drift from the code. They call the client generated from
// tools/openapi-generator/openapi.yaml.

import Afluent
import Clocks
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import OpenAPIRuntime
import RESTServiceOpenAPI
import Synchronization
import Testing
import URLMacro

// Using an OpenAPI-generated client, Calling an operation.
func user(id: Int, configuration: RESTServiceConfiguration) async throws -> Components.Schemas.User {
    let api = Client(serverURL: try Servers.Server1.url(), transport: configuration.openAPITransport)
    return try await DeferredTask(api) { try await $0.getUser(path: .init(id: id)) }
        .respondToRateLimiting(fallback: {
            ExponentialBackoffStrategy(initialDelay: .milliseconds(800), maxDelay: .seconds(60), jitter: .full())
        })
        .retryTransportFailures()
        .tryMap { try $0.ok.body.json }
        .execute()
}

// Using an OpenAPI-generated client, Handling error statuses.
func userIfExists(id: Int, api: Client) async throws -> Components.Schemas.User? {
    do {
        return try await DeferredTask(api) { try await $0.getUser(path: .init(id: id)).ok.body.json }
            .execute()
    } catch HTTPClientError.notFound {
        return nil
    }
}

// Using an OpenAPI-generated client, Streaming bodies.
func byteCount(ofFile name: String, api: Client) async throws -> Int {
    let body = try await DeferredTask(api) { try await $0.downloadFile(path: .init(name: name)).ok.body.binary }
        .execute()
    var count = 0
    for try await chunk in body {
        count += chunk.count
    }
    return count
}

// Using an OpenAPI-generated client, Streaming bodies.
func upload(_ chunks: AsyncStream<ArraySlice<UInt8>>, api: Client) async throws -> String {
    try await DeferredTask(api) {
        try await $0.uploadFile(body: .binary(HTTPBody(chunks, length: .unknown))).created.headers.location
    }
    .execute()
}

@Suite("Article examples: using an OpenAPI-generated client", .timeLimit(.minutes(1)))
struct UsingAnOpenAPIGeneratedClientExamplesTests {
    @Test("The landing page's example retries a timed-out GET and decodes the user")
    func landingPageExample() async throws {
        try await withTestContainer {
            let expected = Components.Schemas.User(id: 42, name: "Ada")
            let sent = Mutex(0)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    let attempt = sent.withLock { sent in
                        sent += 1
                        return sent
                    }
                    guard attempt > 1 else { throw TransportFailure.notSent }
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                        body: HTTPBody(#"{"id":42,"name":"Ada"}"#),
                        url: #URL("https://api.example.com/v1/users/42")
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            let configuration = RESTServiceConfiguration(transport: transport)

            // RESTServiceOpenAPI, Overview: from here to `.execute()`.
            let api = Client(serverURL: try Servers.Server1.url(), transport: configuration.openAPITransport)
            let user = try await DeferredTask(api) { try await $0.getUser(path: .init(id: 42)) }
                .retryTransportFailures()
                .tryMap { try $0.ok.body.json }
                .execute()

            #expect(user == expected)
        }
    }

    @Test("user(id:configuration:) waits out a 429 and decodes the user")
    func userWaitsOutRateLimit() async throws {
        try await withTestContainer {
            let expected = Components.Schemas.User(id: 7, name: "Grace")
            let expectedSent: Int = 2
            let sent = Mutex(0)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    let attempt = sent.withLock { sent in
                        sent += 1
                        return sent
                    }
                    let url = #URL("https://api.example.com/v1/users/7")
                    guard attempt > 1 else {
                        return RESTServiceStreamedResponse(response: HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"]), body: HTTPBody(), url: url)
                    }
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                        body: HTTPBody(#"{"id":7,"name":"Grace"}"#),
                        url: url
                    )
                }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }

            let actual = try await user(id: 7, configuration: RESTServiceConfiguration(transport: transport))

            #expect(actual == expected)
            #expect(sent.withLock { $0 } == expectedSent)
        }
    }

    @Test("userIfExists(id:api:) gives nil for a 404")
    func userIfExistsGivesNilForNotFound() async throws {
        try await withTestContainer {
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .notFound), body: HTTPBody(), url: #URL("https://api.example.com/v1/users/7")))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let api = Client(serverURL: try Servers.Server1.url(), transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            let actual = try await userIfExists(id: 7, api: api)

            #expect(actual == nil)
        }
    }

    @Test("byteCount(ofFile:api:) counts the bytes of the streamed body")
    func byteCountCountsStreamedBytes() async throws {
        try await withTestContainer {
            let expected: Int = 12
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/octet-stream"]),
                    body: HTTPBody(AsyncStream { feed in
                        feed.yield(ArraySlice("first,".utf8))
                        feed.yield(ArraySlice("second".utf8))
                        feed.finish()
                    }, length: .unknown),
                    url: #URL("https://api.example.com/v1/files/report.csv")
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let api = Client(serverURL: try Servers.Server1.url(), transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            let actual = try await byteCount(ofFile: "report.csv", api: api)

            #expect(actual == expected)
        }
    }

    @Test("upload(_:api:) sends the chunks and gives the Location")
    func uploadGivesLocation() async throws {
        try await withTestContainer {
            let expected: String = "/v1/files/1"
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .created, headerFields: [.location: "/v1/files/1"]),
                    body: HTTPBody(),
                    url: #URL("https://api.example.com/v1/files")
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let api = Client(serverURL: try Servers.Server1.url(), transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            let chunks = AsyncStream { feed in
                feed.yield(ArraySlice("a,b".utf8))
                feed.finish()
            }

            let actual = try await upload(chunks, api: api)

            #expect(actual == expected)
        }
    }

    // Using an OpenAPI-generated client, Testing.
    @Test("A user's JSON decodes into a User")
    func userDecodes() async throws {
        try await withTestContainer {
            let expected = Components.Schemas.User(id: 42, name: "Ada")
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                    body: HTTPBody(#"{"id":42,"name":"Ada"}"#),
                    url: #URL("https://api.example.com/v1/users/42")
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }

            let actual = try await user(id: 42, configuration: RESTServiceConfiguration(transport: transport))

            #expect(actual == expected)
        }
    }
}
