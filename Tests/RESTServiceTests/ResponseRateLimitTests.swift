import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("Response: rate limits", .timeLimit(.minutes(1)))
struct ResponseRateLimitTests {
    @Test("A 429 with Retry-After: 30 is rate limited, with a retryAfter of 30 seconds")
    func tooManyRequestsWithRetryAfter() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let expectedRetryAfter = RetryAfter.delaySeconds(30)
            let expectedDelay = Duration.seconds(30)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "30"])))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            let actualRetryAfter = try actual.retryAfter(receivedAt: receivedAt)
            #expect(actual.isRateLimited)
            #expect(actualRetryAfter == expectedRetryAfter)
            #expect(actualRetryAfter?.delay(after: receivedAt) == expectedDelay)
        }
    }

    @Test("A 429 without Retry-After is rate limited, with a nil retryAfter")
    func tooManyRequestsWithoutRetryAfter() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests)))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(actual.isRateLimited)
            #expect(try actual.retryAfter(receivedAt: receivedAt) == nil)
        }
    }

    @Test("A 200 is not rate limited")
    func okIsNotRateLimited() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .ok)))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(!actual.isRateLimited)
        }
    }

    @Test("A 200 carrying Retry-After is not rate limited, and still gives its retryAfter")
    func okWithRetryAfterIsNotRateLimited() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let expectedRetryAfter = RetryAfter.delaySeconds(30)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .ok, headerFields: [.retryAfter: "30"])))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(!actual.isRateLimited)
            #expect(try actual.retryAfter(receivedAt: receivedAt) == expectedRetryAfter)
        }
    }

    @Test("A 503 with a Retry-After date is rate limited, waiting until that date")
    func serviceUnavailableWithRetryAfter() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            // 2026-11-29 00:00:00 UTC; the date is two minutes later.
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let expectedRetryAfter = RetryAfter.httpDate(Date(timeIntervalSince1970: 1_795_910_520))
            let expectedDelay = Duration.seconds(120)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable, headerFields: [.retryAfter: "Sun, 29 Nov 2026 00:02:00 GMT"])))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            let actualRetryAfter = try actual.retryAfter(receivedAt: receivedAt)
            #expect(actual.isRateLimited)
            #expect(actualRetryAfter == expectedRetryAfter)
            #expect(actualRetryAfter?.delay(after: receivedAt) == expectedDelay)
        }
    }

    @Test("A 503 without Retry-After is not rate limited")
    func serviceUnavailableWithoutRetryAfter() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable)))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(!actual.isRateLimited)
            #expect(try actual.retryAfter(receivedAt: receivedAt) == nil)
        }
    }

    @Test("A 503 with a malformed Retry-After is rate limited, and its retryAfter throws MalformedRetryAfter")
    func serviceUnavailableWithMalformedRetryAfter() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable, headerFields: [.retryAfter: "soon"])))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(actual.isRateLimited)
            #expect(throws: MalformedRetryAfter()) { try actual.retryAfter(receivedAt: receivedAt) }
        }
    }

    @Test("A malformed Retry-After throws MalformedRetryAfter", arguments: ["soon", "-30", "30.5", "Sun, 29 Nov 2026 00:02:00 UTC"])
    func malformedRetryAfter(fieldValue: String) async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: fieldValue])))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute()

            #expect(throws: MalformedRetryAfter()) { try actual.retryAfter(receivedAt: receivedAt) }
        }
    }
}
