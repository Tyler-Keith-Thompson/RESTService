import Afluent
import AfluentTesting
import Clocks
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

@Suite("RESTService: responding to rate limiting with the RateLimit field", .timeLimit(.minutes(1)))
struct RespondToRateLimitingRateLimitFieldTests {
    @Test("A 429 or 503 without Retry-After whose RateLimit has a=0;w=5 is sent again only once the clock has advanced 5 seconds", arguments: [
        HTTPResponse.Status.tooManyRequests, .serviceUnavailable,
    ])
    func waitsEffectiveWindow(status: HTTPResponse.Status) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=5"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: status, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(4))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A Retry-After takes precedence over the RateLimit field's effective window, shorter or longer", arguments: [
        ("2", "\"default\";a=0;w=50", 2), ("20", "\"dynamic\";a=0;w=5", 20),
    ])
    func retryAfterTakesPrecedence(retryAfter: String, rateLimit: String, seconds: Int) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [.retryAfter: retryAfter, RateLimit.fieldName: rateLimit]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(seconds - 1))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A Retry-After that doesn't parse leaves the RateLimit field's effective window as the wait")
    func malformedRetryAfterFallsBackToRateLimit() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [.retryAfter: "soon", RateLimit.fieldName: "\"default\";a=0;w=5"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(4))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("With several policies out of quota, the longest effective window is waited, and policies with quota left don't count")
    func longestExhaustedWindow() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [RateLimit.fieldName: "minute;a=0;w=3, hour;a=0;w=7, day;a=5;w=60"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(6))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A RateLimit field with quota left, no window or that doesn't parse waits the fallback's backoff", arguments: [
        "\"default\";a=15;w=40", "\"default\";a=0", "\"default\";w=5", "\"default\";a=0;w=-5", "\"default\";a=0;w=5, 5;a=0;w=5", "",
    ])
    func waitsFallbackWithoutExhaustedWindow(rateLimit: String) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [RateLimit.fieldName: rateLimit]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(3)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(2))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("An effective window longer than maximumWait throws the 429 at once, with no sleep on the clock or request sent again")
    func maximumWaitExceeded() async throws {
        actor Finished {
            var isFinished = false

            func finish() { isFinished = true }
        }
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let expectedRateLimit: String = "\"daily\";a=0;w=36000"
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [RateLimit.fieldName: expectedRateLimit])),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let finished = Finished()
            let work = sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }, maximumWait: .seconds(60))
            let execution = Task {
                do {
                    let output = try await work.execute()
                    await finished.finish()
                    return output
                } catch {
                    await finished.finish()
                    throw error
                }
            }
            // Whichever comes first: the work finishing, or a sleep it would wait in.
            @Sendable func isSettled() async -> Bool {
                guard await !finished.isFinished else { return true }
                return await (try? clock.checkSuspension()) == nil
            }
            try await wait(until: await isSettled(), timeout: .seconds(30))

            let actualSuspended = await (try? clock.checkSuspension()) == nil
            // Past any wait the answer could ask for, so a sleep the work is in ends and a failure
            // here doesn't also hang the test.
            await clock.advance(by: .seconds(36_000))
            func awaitExecution() async throws {
                _ = try await execution.value
            }
            let error = await #expect(throws: HTTPClientError.self) { try await awaitExecution() }

            #expect(!actualSuspended)
            #expect(error?.response?.headerFields[RateLimit.fieldName] == expectedRateLimit)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("An effective window of 0 on a policy out of quota retries at once the first time, then waits the fallback")
    func zeroWindowRetriesAtOnceOnce() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=0"]
            let expectedAfterImmediate: Int = 2
            let expectedBeforeFallback: Int = 2
            let expectedSent: Int = 3
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(3)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            let actualAfterImmediate = session.receivedRequests.count
            await clock.advance(by: .seconds(2))
            let actualBeforeFallback = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualAfterImmediate == expectedAfterImmediate)
            #expect(actualBeforeFallback == expectedBeforeFallback)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A RateLimit field of a=0;w=30 on a response from a cache, with an Age above 0 or one that doesn't parse, is ignored for the fallback's backoff", arguments: [
        "5", "1, 0", "soon",
    ])
    func cachedResponseWaitsFallback(age: String) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [.age: age, RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(3)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(2))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A RateLimit field of a=0;w=30 with Age: 0, or a list whose first member is 0, waits the 30-second effective window", arguments: [
        "0", " 0 ", "0, 7",
    ])
    func zeroAgeWaitsEffectiveWindow(age: String) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [.age: age, RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(3)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(29))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A Retry-After on a response from a cache is still waited, as Age makes only the RateLimit field stale")
    func cachedResponseKeepsRetryAfter() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [.age: "5", .retryAfter: "10", RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(9))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("An effective window past 2^31 seconds waits 2^31 seconds, rather than a wait a real clock can't sleep")
    func effectiveWindowCapped() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=999999999999999"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(2_147_483_647))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }
}
