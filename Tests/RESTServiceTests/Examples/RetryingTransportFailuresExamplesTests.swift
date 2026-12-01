// The examples of the "Retrying transport failures" article, verbatim, so the article cannot drift
// from the code.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

// Retrying transport failures, Overview: from here to the end of `profileRetryingOnce(at:from:)`.
func profileRetryingOnce(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .retryTransportFailures()
        .execute()
        .data
}

// Retrying transport failures, How many times, and how long to wait: from here to the end of
// `feed(at:from:)`.
func feed(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .retryTransportFailures(retries: 3, backoff: {
            ExponentialBackoffStrategy(initialDelay: .milliseconds(500), maxDelay: .seconds(10), jitter: .full())
        })
        .execute()
        .data
}

// Retrying transport failures, Methods that aren't idempotent: from here to the end of
// `submitPayment(_:key:at:with:)`. `HTTPField.Name.idempotencyKey` is the one
// HandlingRateLimitsExamplesTests declares.
func submitPayment(_ payment: Data, key: String, at url: URL, with client: any RESTService) async throws -> HTTPResponse.Status {
    try await client.post(url, body: payment) {
        var request = $0
        request.headerFields[.idempotencyKey] = key
        return request
    }
    .retryTransportFailures(retryingNonIdempotentMethods: true)
    .execute()
    .response
    .status
}

// Retrying transport failures, With rate limiting: from here to the end of
// `resilientProfile(at:from:)`.
func resilientProfile(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .respondToRateLimiting(fallback: {
            ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(30), jitter: .full())
        })
        .retryTransportFailures()
        .execute()
        .data
}

@Suite("Article examples: retrying transport failures", .timeLimit(.minutes(1)))
struct RetryingTransportFailuresExamplesTests {
    @Test("Overview: a GET that times out is sent once more and returns the success")
    func retriesOnce() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/me")
            let expected = Data("Ada".utf8)
            let expectedSent: Int = 2
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await profileRetryingOnce(at: url, from: client)

            #expect(actual == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("How many times, and how long to wait: three lost connections are retried, then the feed arrives")
    func retriesThreeTimes() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/feed")
            let expected = Data("feed".utf8)
            let expectedSent: Int = 4
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.networkConnectionLost)),
                NetworkStub(url, fail: URLError(.networkConnectionLost)),
                NetworkStub(url, fail: URLError(.networkConnectionLost)),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await feed(at: url, from: client)

            #expect(actual == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Methods that aren't idempotent: a POST with an idempotency key that times out is sent again with the same key")
    func paymentRetried() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/payments")
            let key = "4f1b"
            let expected: HTTPResponse.Status = .created
            let expectedKeys: [String?] = [key, key]
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, fail: URLError(.timedOut)),
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await submitPayment(Data("{}".utf8), key: key, at: url, with: client)

            #expect(actual == expected)
            #expect(session.receivedRequests.map { $0.headerFields[.idempotencyKey] } == expectedKeys)
        }
    }

    @Test("With rate limiting: a 429, then a lost connection, then the profile")
    func stackedWithRateLimiting() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/me")
            let expected = Data("Ada".utf8)
            let expectedSent: Int = 3
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"])),
                NetworkStub(url, fail: URLError(.networkConnectionLost)),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await resilientProfile(at: url, from: client)

            #expect(actual == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Logging: each retry logs an info record with the method, host and cause")
    func retryLogsInfo() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/me")
            let logs = RecordedLogs()
            let expectedMessage: String = "Retrying a request after a transport failure"
            let expectedMetadata: Logger.Metadata = ["method": "GET", "host": "api.example.com", "cause": "timedOut"]
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let client = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await profileRetryingOnce(at: url, from: client)

            let actual = try #require(logs.records.first { $0.level == .info })
            #expect(actual.message == expectedMessage)
            #expect(actual.metadata == expectedMetadata)
        }
    }
}
