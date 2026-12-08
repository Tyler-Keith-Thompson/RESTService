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
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTService: pacing requests to the RateLimit field", .timeLimit(.minutes(1)))
struct PacingToRateLimitTests {
    @Test("With the operator, a request after a response whose RateLimit has a=0;w=30 is sent only once the clock has advanced 30 seconds")
    func waitsEffectiveWindowBeforeSending() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await sut.get(first).pacingToRateLimit().execute()

            let execution = Task { try await sut.get(second).pacingToRateLimit().execute() }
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

    @Test("With the operator, a request after a response whose RateLimit asks for no wait is sent at once", arguments: [
        // Quota left, no field, a policy out of quota with no window, and a malformed field (no `a`).
        "\"default\";a=5;w=30", nil, "\"default\";a=0", "\"default\";w=30",
    ])
    func sendsAtOnceWithoutSpentQuota(rateLimit: String?) async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            var headerFields = HTTPFields()
            headerFields[RateLimit.fieldName] = rateLimit
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await sut.get(first).pacingToRateLimit().execute()

            let actual = try await sut.get(second).pacingToRateLimit().execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Without the operator, a request after a paced response whose RateLimit has a=0;w=30 is sent at once")
    func unpacedRequestIsNotHeld() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await sut.get(first).pacingToRateLimit().execute()

            let actual = try await sut.get(second).execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A response to a request sent without the operator isn't recorded, so a paced request after it is sent at once")
    func unpacedResponseIsNotRecorded() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await sut.get(first).execute()

            let actual = try await sut.get(second).pacingToRateLimit().execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Spent quota holds back only its own origin: another host, port or scheme is sent at once", arguments: [
        #URL("https://other.example.com/second"), #URL("https://example.com:8443/second"), #URL("http://example.com/second"),
    ])
    func anotherOriginIsNotHeld(second: URL) async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await sut.get(first).pacingToRateLimit().execute()

            let actual = try await sut.get(second).pacingToRateLimit().execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A later response reporting quota left under the spent policy ends the wait, so the next request is sent at once")
    func laterQuotaClearsTheWait() async throws {
        try await withTestContainer {
            let slow = #URL("https://example.com/slow")
            let spending = #URL("https://example.com/spending")
            let after = #URL("https://example.com/after")
            let gate = ResponseGate()
            let expectedSent: Int = 3
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(slow, respond: StubbedResponse(headerFields: [RateLimit.fieldName: "\"default\";a=5;w=30"]), heldBy: gate),
                NetworkStub(spending, respond: StubbedResponse(headerFields: [RateLimit.fieldName: "\"default\";a=0;w=30"])),
                NetworkStub(after, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            // The slow request is sent before any quota is spent, and answered with quota left only
            // after the spending one has been answered with none.
            let slowExecution = Task { try await sut.get(slow).pacingToRateLimit().execute() }
            try await gate.requestReceived()
            _ = try await sut.get(spending).pacingToRateLimit().execute()
            gate.open()
            _ = try await slowExecution.value

            let actual = try await sut.get(after).pacingToRateLimit().execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A response that came from a cache, with an Age above 0 or one that doesn't read, is ignored, so the next request is sent at once", arguments: [
        "5", "soon",
    ])
    func cachedResponseIsIgnored(age: String) async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30", .age: age]
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await sut.get(first).pacingToRateLimit().execute()

            let actual = try await sut.get(second).pacingToRateLimit().execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("An error status carrying a=0;w=30 holds the next paced request for 30 seconds", arguments: [
        HTTPResponse.Status.tooManyRequests, .serviceUnavailable,
    ])
    func errorStatusIsRecorded(status: HTTPResponse.Status) async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(status: status, headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try? await sut.get(first).pacingToRateLimit().execute()

            let execution = Task { try await sut.get(second).pacingToRateLimit().execute() }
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

    @Test("With several policies out of quota, the next request waits for the longest window, and a policy with quota left doesn't count")
    func longestSpentWindowWins() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [RateLimit.fieldName: "minute;a=0;w=10, hour;a=0;w=60, day;a=5;w=600"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await sut.get(first).pacingToRateLimit().execute()

            let execution = Task { try await sut.get(second).pacingToRateLimit().execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))
            await clock.advance(by: .seconds(59))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A response with a Retry-After that reads isn't paced by its RateLimit field, so the next request is sent at once")
    func retryAfterTakesPrecedence() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [.retryAfter: "0", RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try? await sut.get(first).pacingToRateLimit().execute()

            let actual = try await sut.get(second).pacingToRateLimit().execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A streamed request after a response whose RateLimit has a=0;w=30 is sent only once the clock has advanced 30 seconds")
    func pacesStreamedRequests() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expected: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await sut.streamRequest(first) { $0.response.status }.pacingToRateLimit().execute()

            let execution = Task { try await sut.streamRequest(second) { $0.response.status }.pacingToRateLimit().execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))
            await clock.advance(by: .seconds(29))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    // The operator binds its pacer for the task executing its work, so this pins that the binding
    // reaches requests made inside Afluent's operators and the package's other operators.
    @Test("Requests built inside flatMap, behind respondToRateLimiting and retryTransportFailures, are recorded and paced")
    func pacesRequestsInsideOtherOperators() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await DeferredTask {}
                .flatMap { sut.get(first).eraseToAnyUnitOfWork() }
                .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
                .pacingToRateLimit()
                .execute()

            let execution = Task {
                try await DeferredTask {}
                    .flatMap { sut.get(second).eraseToAnyUnitOfWork() }
                    .retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
                    .pacingToRateLimit()
                    .execute()
            }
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

    @Test("Applied outside respondToRateLimiting, a 429 with a=0;w=30 is retried after 30 seconds, with no second wait for the pacing")
    func composesWithRespondToRateLimiting() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let execution = Task {
                try await sut.get(url)
                    .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
                    .pacingToRateLimit()
                    .execute()
            }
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

    @Test("Cancelling a request while it waits for spent quota throws CancellationError and sends nothing")
    func cancelledWhileWaitingSendsNothing() async throws {
        try await withTestContainer {
            let first = #URL("https://example.com/first")
            let second = #URL("https://example.com/second")
            let headerFields: HTTPFields = [RateLimit.fieldName: "\"default\";a=0;w=30"]
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(first, respond: StubbedResponse(headerFields: headerFields)),
                NetworkStub(second, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTServiceRateLimitPacer.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            _ = try await sut.get(first).pacingToRateLimit().execute()
            let execution = Task { try await sut.get(second).pacingToRateLimit().execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            execution.cancel()
            var actual: (any Error)?
            do {
                _ = try await execution.value
            } catch {
                actual = error
            }

            #expect(actual is CancellationError)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }
}
