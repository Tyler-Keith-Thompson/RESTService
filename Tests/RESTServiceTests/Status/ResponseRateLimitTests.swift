import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

@Suite("HTTPResponse: rate limits", .timeLimit(.minutes(1)))
struct ResponseRateLimitTests {
    @Test("A 429 with Retry-After: 30 throws HTTPClientError whose response is rate limited, with a retryAfter of 30 seconds")
    func tooManyRequestsWithRetryAfter() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let expectedRetryAfter = RetryAfter.delaySeconds(30)
            let expectedDelay = Duration.seconds(30)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "30"])))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.self) { try await execute() }

            let actual = try #require(error?.response)
            let actualRetryAfter = try actual.retryAfter(receivedAt: receivedAt)
            #expect(actual.isRateLimited)
            #expect(actualRetryAfter == expectedRetryAfter)
            #expect(actualRetryAfter?.delay(after: receivedAt) == expectedDelay)
        }
    }

    @Test("A 429 without Retry-After throws HTTPClientError whose response is rate limited, with a nil retryAfter")
    func tooManyRequestsWithoutRetryAfter() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.self) { try await execute() }

            let actual = try #require(error?.response)
            #expect(actual.isRateLimited)
            #expect(try actual.retryAfter(receivedAt: receivedAt) == nil)
        }
    }

    @Test("A 200 is not rate limited")
    func okIsNotRateLimited() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .ok)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute().response

            #expect(!actual.isRateLimited)
        }
    }

    @Test("A 200 carrying Retry-After is not rate limited, and still gives its retryAfter")
    func okWithRetryAfterIsNotRateLimited() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let expectedRetryAfter = RetryAfter.delaySeconds(30)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .ok, headerFields: [.retryAfter: "30"])))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(url).execute().response

            #expect(!actual.isRateLimited)
            #expect(try actual.retryAfter(receivedAt: receivedAt) == expectedRetryAfter)
        }
    }

    @Test("A 503 with a Retry-After date throws HTTPServerError, not rate limited, whose response waits until that date")
    func serviceUnavailableWithRetryAfter() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            // 2026-11-29 00:00:00 UTC; the date is two minutes later.
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let expectedRetryAfter = RetryAfter.httpDate(Date(timeIntervalSince1970: 1_795_910_520))
            let expectedDelay = Duration.seconds(120)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable, headerFields: [.retryAfter: "Sun, 29 Nov 2026 00:02:00 GMT"])))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPServerError.self) { try await execute() }

            let actual = try #require(error?.response)
            let actualRetryAfter = try actual.retryAfter(receivedAt: receivedAt)
            #expect(!actual.isRateLimited)
            #expect(actualRetryAfter == expectedRetryAfter)
            #expect(actualRetryAfter?.delay(after: receivedAt) == expectedDelay)
        }
    }

    @Test("A malformed Retry-After throws MalformedRetryAfter", arguments: ["soon", "-30", "30.5", "Sun, 29 Nov 2026 00:02:00 UTC"])
    func malformedRetryAfter(fieldValue: String) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: fieldValue])))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func execute() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.self) { try await execute() }

            let actual = try #require(error?.response)
            #expect(throws: MalformedRetryAfter()) { try actual.retryAfter(receivedAt: receivedAt) }
        }
    }
}
