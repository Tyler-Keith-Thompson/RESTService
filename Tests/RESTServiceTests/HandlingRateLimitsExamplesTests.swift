// The examples of the "Handling rate limits" article, verbatim, so the article cannot drift from
// the code.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import RESTService
import RESTServiceTestSupport
import Testing

// Handling rate limits, Reading Retry-After yourself: from here to the end of
// `profileWaitingOnce(at:from:clock:)`.
func profileWaitingOnce(at url: URL, from client: any RESTService, clock: some Clock<Duration>) async throws -> Data {
    do {
        return try await client.get(url).execute().data
    } catch let error as HTTPClientError where error == .tooManyRequests {
        let receivedAt = Date()
        guard let retryAfter = try error.response?.retryAfter(receivedAt: receivedAt) else { throw error }
        try await clock.sleep(for: retryAfter.delay(after: receivedAt))
        return try await client.get(url).execute().data
    }
}

// Handling rate limits, Retrying with the operator: from here to the end of
// `profile(at:from:)`.
func profile(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .respondToRateLimiting(
            fallback: { ExponentialBackoffStrategy(initialDelay: .milliseconds(800), maxDelay: .seconds(60), jitter: .full()) },
            maximumWait: .seconds(120)
        )
        .execute()
        .data
}

// Handling rate limits, Methods that aren't idempotent: from here to the end of
// `placeOrder(_:key:at:with:)`.
extension HTTPField.Name {
    // A token, the only thing the initializer checks, so the unwrap can't fail.
    static let idempotencyKey = HTTPField.Name("Idempotency-Key")!
}

func placeOrder(_ order: Data, key: String, at url: URL, with client: any RESTService) async throws -> HTTPResponse.Status {
    try await client.post(url, body: order) {
        var request = $0
        request.headerFields[.idempotencyKey] = key
        return request
    }
    .respondToRateLimiting(
        fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(30), jitter: .full()) },
        retryingNonIdempotentMethods: true
    )
    .execute()
    .response
    .status
}

// Handling rate limits, Transport failures: from here to the end of `resilientProfile(at:from:)`.
func resilientProfile(at url: URL, from client: any RESTService) async throws -> Data {
    try await client.get(url)
        .respondToRateLimiting(fallback: {
            ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(30), jitter: .full())
        })
        .retry(2, on: RESTServiceError.self)
        .execute()
        .data
}

@Suite("Article examples: handling rate limits", .timeLimit(.minutes(1)))
struct HandlingRateLimitsExamplesTests {
    @Test("Reading Retry-After yourself: a 429 is waited out and sent once more")
    func waitingOnce() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/me"))
            let expected = Data("Ada".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "5"])),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await profileWaitingOnce(at: url, from: client, clock: ImmediateClock())

            #expect(actual == expected)
            #expect(session.receivedRequests.count == 2)
        }
    }

    @Test("Retrying with the operator: a 503 with no Retry-After waits the fallback, then succeeds")
    func operatorRetries() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/me"))
            let expected = Data("Ada".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable)),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceNow.register { Date(timeIntervalSince1970: 1_800_000_000) }
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await profile(at: url, from: client)

            #expect(actual == expected)
        }
    }

    @Test("Retrying with the operator: a Retry-After past maximumWait throws the 429 without waiting")
    func operatorGivesUpPastMaximumWait() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/me"))
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "600"])),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(TestClock()) }
            Container.RESTServiceNow.register { Date(timeIntervalSince1970: 1_800_000_000) }
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                _ = try await profile(at: url, from: client)
            }

            await #expect(throws: HTTPClientError.tooManyRequests) { try await execute() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Methods that aren't idempotent: a POST with an idempotency key is sent again after a 429, with its key")
    func postWithKeyRetries() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/orders"))
            let key: String = "order-1"
            let expected: HTTPResponse.Status = .created
            let expectedKeys: [String?] = [key, key]
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"])),
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceNow.register { Date(timeIntervalSince1970: 1_800_000_000) }
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await placeOrder(Data("{}".utf8), key: key, at: url, with: client)

            #expect(actual == expected)
            #expect(session.receivedRequests.map { $0.headerFields[.idempotencyKey] } == expectedKeys)
        }
    }

    @Test("Transport failures: a lost connection is retried by retry, outside the rate limiting")
    func transportFailureRetried() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/me"))
            let expected = Data("Ada".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.networkConnectionLost)),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await resilientProfile(at: url, from: client)

            #expect(actual == expected)
        }
    }

    @Test("Logging: each retry logs an info record with the status and the wait")
    func retryLogsInfo() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/me"))
            let logs = RecordedLogs()
            let expectedStatus: String = "429"
            let expectedWait: String = "5.0 seconds"
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "5"])),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceNow.register { Date(timeIntervalSince1970: 1_800_000_000) }
            let client = Container.RESTService(RESTServiceConfiguration(session: session))

            _ = try await profile(at: url, from: client)

            let actual = try #require(logs.records.first { $0.level == .info })
            #expect(actual.metadata["status"] == .string(expectedStatus))
            #expect(actual.metadata["wait"] == .string(expectedWait))
        }
    }
}
