// The tests that read logs, as their rules are about them: what each outcome logs and at which
// level, that cancellation is never logged as a failure, and that credentials are never logged at
// all. Each registers a recording logger of its own, so the records it reads are its own.

import Afluent
import AfluentTesting
import Clocks
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

@Suite("RESTService: logging", .timeLimit(.minutes(1)))
struct RESTServiceLoggingTests {
    @Test("The default logger is labelled RESTService")
    func defaultLoggerLabel() {
        withTestContainer {
            let expected: String = "RESTService"
            Container.RESTServiceLogger.useProduction()

            let actual = Container.RESTServiceLogger()

            #expect(actual.label == expected)
        }
    }

    @Test("A request answered with a success logs one debug record, with its method and host alone")
    func sentRequestLogsDebug() async throws {
        try await withTestContainer {
            let url = #URL("https://sent.example.com/users/42?email=ada%40example.com")
            let expectedMessages: [String] = ["Handing request to transport"]
            let expectedLevels: [Logger.Level] = [.debug]
            let expectedMetadata: Logger.Metadata = ["method": "GET", "host": "sent.example.com"]
            let logs = RecordedLogs()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTService.useProduction()
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await sut.get(url).execute()

            let actual = logs.records
            #expect(actual.map(\.message) == expectedMessages)
            #expect(actual.map(\.level) == expectedLevels)
            #expect(actual.first?.metadata == expectedMetadata)
        }
    }

    @Test("A request answered with an error status logs a notice with the status")
    func errorStatusLogsNotice() async throws {
        await withTestContainer {
            let url = #URL("https://error-status.example.com/users/42")
            let expectedMessages: [String] = ["Handing request to transport", "Request answered with an error status"]
            let expectedLevels: [Logger.Level] = [.debug, .notice]
            let expectedMetadata: Logger.Metadata = ["method": "GET", "host": "error-status.example.com", "status": "404"]
            let logs = RecordedLogs()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .notFound)))
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTService.useProduction()
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            await #expect(throws: HTTPClientError.notFound) { try await get() }

            let actual = logs.records
            #expect(actual.map(\.message) == expectedMessages)
            #expect(actual.map(\.level) == expectedLevels)
            #expect(actual.last?.metadata == expectedMetadata)
        }
    }

    @Test("A transport failure logs a notice with the error's case and code, not an error")
    func transportFailureLogsNotice() async throws {
        await withTestContainer {
            let url = #URL("https://transport.example.com/users")
            let expectedMessages: [String] = ["Handing request to transport", "Request failed"]
            let expectedLevels: [Logger.Level] = [.debug, .notice]
            let expectedMetadata: Logger.Metadata = [
                "method": "GET",
                "host": "transport.example.com",
                "error": "transportFailed",
                "failure": "timedOut",
            ]
            let logs = RecordedLogs()
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.timedOut)))
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTService.useProduction()
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            await #expect(throws: RESTServiceError.self) { try await get() }

            let actual = logs.records
            #expect(actual.map(\.message) == expectedMessages)
            #expect(actual.map(\.level) == expectedLevels)
            #expect(actual.last?.metadata == expectedMetadata)
        }
    }

    @Test("Cancelling work in flight throws CancellationError and logs no error, only debug records")
    func cancellationIsNotLoggedAsAnError() async throws {
        try await withTestContainer {
            let url = #URL("https://cancelled-in-flight.example.com/users")
            let expectedMessages: [String] = ["Handing request to transport", "Request cancelled"]
            let expectedLevels: [Logger.Level] = [.debug, .debug]
            let logs = RecordedLogs()
            let gate = ResponseGate()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(), heldBy: gate))
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTService.useProduction()
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).execute() }
            try await gate.requestReceived()

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            let actual = logs.records
            #expect(actual.map(\.message) == expectedMessages)
            #expect(actual.map(\.level) == expectedLevels)
        }
    }

    @Test("A request's Authorization value, and the 401 answering it, are never logged")
    func credentialsAreNotLogged() async throws {
        await withTestContainer {
            let url = #URL("https://credentials.example.com/me")
            let token: String = "logged-token-must-not-appear"
            let challenge: String = #"Bearer realm="logging", error="invalid_token""#
            let stubbed = StubbedResponse(status: .unauthorized, headerFields: [.wwwAuthenticate: challenge])
            let logs = RecordedLogs()
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTService.useProduction()
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func get() async throws {
                _ = try await sut.get(url) {
                    var request = $0
                    request.headerFields.setValue(Authorization(try .bearer(token)))
                    return request
                }.execute()
            }
            await #expect(throws: HTTPClientError.unauthorized) { try await get() }

            let actual = logs.records
            #expect(!actual.isEmpty)
            #expect(actual.allSatisfy { record in !"\(record.message) \(record.metadata)".contains(token) })
        }
    }

    @Test("respondToRateLimiting logs each retry at info, once its Retry-After wait is over, with the status and the wait")
    func rateLimitedRetryLogsInfo() async throws {
        try await withTestContainer {
            let url = #URL("https://retried.example.com/users?page=2")
            let retrying: String = "Retrying a rate-limited request"
            let expectedBeforeWait: Int = 0
            let expectedLevels: [Logger.Level] = [.info]
            let expectedMetadata: Logger.Metadata = [
                "method": "GET",
                "host": "retried.example.com",
                "status": "429",
                "cause": "throttled",
                "wait": "5.0 seconds",
            ]
            let logs = RecordedLogs()
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "5"])),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTService.useProduction()
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute() }
            // The wait has begun once the clock holds a sleep; checkSuspension throws while it does.
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))
            let actualBeforeWait = logs.records.filter { $0.message == retrying }.count

            await clock.advance(by: .seconds(5))
            _ = try await execution.value

            let actual = logs.records.filter { $0.message == retrying }
            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.map(\.level) == expectedLevels)
            #expect(actual.first?.metadata == expectedMetadata)
        }
    }

    @Test("respondToRateLimiting giving up logs no error: each retry at info with the fallback's wait, each 429 a notice")
    func rateLimitedGiveUpLogsNoError() async throws {
        await withTestContainer {
            let url = #URL("https://gave-up.example.com/users")
            let expectedMessages: [String] = [
                "Handing request to transport", "Request answered with an error status",
                "Retrying a rate-limited request",
                "Handing request to transport", "Request answered with an error status",
            ]
            let expectedLevels: [Logger.Level] = [.debug, .notice, .info, .debug, .notice]
            let expectedWait: Logger.MetadataValue = "fallback"
            let logs = RecordedLogs()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests)))
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTService.useProduction()
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).respondToRateLimiting(retries: 1, fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            }
            await #expect(throws: HTTPClientError.tooManyRequests) { try await execute() }

            let actual = logs.records
            let actualWait = actual.first { $0.level == .info }?.metadata["wait"]
            #expect(actual.map(\.message) == expectedMessages)
            #expect(actual.map(\.level) == expectedLevels)
            #expect(actualWait == expectedWait)
        }
    }
}
