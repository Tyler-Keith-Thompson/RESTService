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

@Suite("RESTService: responding to rate limiting", .timeLimit(.minutes(1)))
struct RespondToRateLimitingTests {
    @Test("A 429 with Retry-After: 5 is sent again only once the clock has advanced 5 seconds")
    func waitsRetryAfterSeconds() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedBeforeWait: Int = 1
            let expectedAfterWait: Int = 2
            let expected = Data("users".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "5"])),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute() }
            // The wait has begun once the clock holds a sleep; checkSuspension throws while it does.
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(4))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.data == expected)
            #expect(session.receivedRequests.count == expectedAfterWait)
        }
    }

    @Test("Once the retries are spent, the last 429 is thrown with its response")
    func throwsLastErrorAfterLimit() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 3
            let expectedStatus: HTTPResponse.Status = .tooManyRequests
            let expectedBody = Data("third".utf8)
            let rateLimited: HTTPFields = [.retryAfter: "1"]
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: rateLimited, body: Data("first".utf8))),
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: rateLimited, body: Data("second".utf8))),
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: rateLimited, body: expectedBody)),
                NetworkStub(url, respond: StubbedResponse(body: Data("never".utf8)))
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).respondToRateLimiting(retries: 2, fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute()
            }
            let error = await #expect(throws: HTTPClientError.self) { try await execute() }

            #expect(error?.response?.status == expectedStatus)
            #expect(error?.data == expectedBody)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Without the operator, a 429 throws HTTPClientError.tooManyRequests and is never sent again")
    func withoutOperatorNeverResends() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "0"])),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual: Bool
            do {
                _ = try await sut.get(url).execute()
                actual = false
            } catch HTTPClientError.tooManyRequests {
                actual = true
            }

            #expect(actual)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Cancelling during the wait throws CancellationError and sends no other request")
    func cancelledDuringWait() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "5"])),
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

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A 503 with a Retry-After is sent again after its wait")
    func waitsServiceUnavailableRetryAfter() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable, headerFields: [.retryAfter: "2"])),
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

            await clock.advance(by: .seconds(1))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A 429 or 503 without a readable Retry-After waits the fallback's backoff", arguments: [
        (HTTPResponse.Status.tooManyRequests, nil as String?), (.tooManyRequests, "soon"),
        (.serviceUnavailable, nil), (.serviceUnavailable, "soon"),
    ])
    func waitsFallbackWhenRetryAfterUnreadable(status: HTTPResponse.Status, retryAfter: String?) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            var headerFields = HTTPFields()
            headerFields[.retryAfter] = retryAfter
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

    @Test("A Retry-After date is measured from the response's Date field, not the client's clock")
    func measuresRetryAfterDateFromDateField() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            // The server's Date is ten seconds before the date asked for. Measured from when the
            // response arrived, the real date, the wait would be some other length.
            let headerFields: HTTPFields = [.date: "Fri, 15 Jan 2027 08:00:00 GMT", .retryAfter: "Fri, 15 Jan 2027 08:00:10 GMT"]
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

    @Test("Without a Date field that parses, a Retry-After date long past, measured from when the response arrived, is sent again at once", arguments: [
        nil as String?, "yesterday",
    ])
    func pastRetryAfterDateWithoutDateFieldRetriesAtOnce(dateField: String?) async throws {
        actor Finished {
            var isFinished = false

            func finish() { isFinished = true }
        }
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            // Decades before any date the test runs on, so the real date it is measured from
            // can't make it a wait.
            var headerFields: HTTPFields = [.retryAfter: "Sun, 06 Nov 1994 08:49:37 GMT"]
            headerFields[.date] = dateField
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable, headerFields: headerFields)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let finished = Finished()
            let work = sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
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
            // Past the fallback's wait, so a sleep the work is in ends and a failure here doesn't
            // also hang the test.
            await clock.advance(by: .seconds(3_600))
            let actual = try await execution.value

            #expect(!actualSuspended)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Without a Date field that parses, a Retry-After date far ahead, measured from when the response arrived, past maximumWait throws at once", arguments: [
        nil as String?, "yesterday",
    ])
    func futureRetryAfterDateWithoutDateFieldExceedsMaximumWait(dateField: String?) async throws {
        actor Finished {
            var isFinished = false

            func finish() { isFinished = true }
        }
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            // Centuries after any date the test runs on, so measured from the real date it is
            // always longer than the maximum wait.
            let expectedRetryAfter: String = "Fri, 31 Dec 9999 23:59:59 GMT"
            var headerFields: HTTPFields = [.retryAfter: expectedRetryAfter]
            headerFields[.date] = dateField
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .serviceUnavailable, headerFields: headerFields)),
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
            // Past the maximum wait, so a sleep the work is in ends and a failure here doesn't
            // also hang the test.
            await clock.advance(by: .seconds(3_600))
            func awaitExecution() async throws {
                _ = try await execution.value
            }
            let error = await #expect(throws: HTTPServerError.self) { try await awaitExecution() }

            #expect(!actualSuspended)
            #expect(error?.response?.headerFields[.retryAfter] == expectedRetryAfter)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A Retry-After date already past is sent again at once, with no sleep on the clock", arguments: ["0", "Thu, 14 Jan 2027 08:00:00 GMT"])
    func pastRetryAfterRetriesAtOnce(retryAfter: String) async throws {
        actor Finished {
            var isFinished = false

            func finish() { isFinished = true }
        }
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            // The server's Date is a day after the date asked for.
            let headerFields: HTTPFields = [.date: "Fri, 15 Jan 2027 08:00:00 GMT", .retryAfter: retryAfter]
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
            let finished = Finished()
            let work = sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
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
            // Past any wait these answers could ask for, so a sleep the work is in ends and a
            // failure here doesn't also hang the test. Not `run()`, whose 0.5-second wall-clock
            // limit fails a test on a busy machine even when nothing sleeps.
            await clock.advance(by: .seconds(3_600))
            let actual = try await execution.value

            #expect(!actualSuspended)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Only the first Retry-After asking for no wait retries at once; the next waits the fallback")
    func immediateRetryOnlyOnce() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedAfterImmediate: Int = 2
            let expectedBeforeFallback: Int = 2
            let expectedSent: Int = 3
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "0"])),
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "0"])),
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

    @Test("A Retry-After longer than maximumWait throws the 429 at once, with no sleep on the clock or request sent again")
    func maximumWaitExceeded() async throws {
        actor Finished {
            var isFinished = false

            func finish() { isFinished = true }
        }
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let expectedRetryAfter: String = "3600"
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: expectedRetryAfter])),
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
            // Past any wait these answers could ask for, so a sleep the work is in ends and a
            // failure here doesn't also hang the test. Not `run()`, whose 0.5-second wall-clock
            // limit fails a test on a busy machine even when nothing sleeps.
            await clock.advance(by: .seconds(3_600))
            func awaitExecution() async throws {
                _ = try await execution.value
            }
            let error = await #expect(throws: HTTPClientError.self) { try await awaitExecution() }

            #expect(!actualSuspended)
            #expect(error?.response?.headerFields[.retryAfter] == expectedRetryAfter)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A Retry-After of exactly maximumWait is waited out")
    func maximumWaitBoundary() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "60"])),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }, maximumWait: .seconds(60)).execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("When the fallback declines, the 429 is thrown though retries remain")
    func fallbackDeclining() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                // One attempt, the first, so it never allows a retry.
                _ = try await sut.get(url).respondToRateLimiting(retries: 3, fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1), maxCount: 1) }).execute()
            }

            await #expect(throws: HTTPClientError.tooManyRequests) { try await execute() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("With no retries, a 429 is thrown at once")
    func zeroRetries() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "0"])),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).respondToRateLimiting(retries: 0, fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute()
            }

            await #expect(throws: HTTPClientError.tooManyRequests) { try await execute() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("By default the work retries three times")
    func defaultRetries() async throws {
        await withTestContainer {
            let expectedSent: Int = 4
            let url = #URL("https://example.com/users")
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"])))
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute()
            }

            await #expect(throws: HTTPClientError.tooManyRequests) { try await execute() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A request with an idempotent method is retried", arguments: [
        HTTPRequest.Method.get, .head, .options, .trace, .put, .delete,
    ])
    func idempotentMethodsRetried(method: HTTPRequest.Method) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 2
            let session = URLSession.stubbed(
                NetworkStub(url, method: method, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"])),
                NetworkStub(url, method: method, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await sut.request(url, method: method, body: nil) { $0 }.respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute()

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    // "PURGE" is a valid token, so the extension method's initializer never returns nil.
    @Test("A request with a method that isn't idempotent throws its 429 or 503 unretried", arguments: [
        (HTTPRequest.Method.post, HTTPResponse.Status.tooManyRequests), (.patch, .tooManyRequests), (HTTPRequest.Method("PURGE")!, .tooManyRequests),
        (.post, .serviceUnavailable),
    ])
    func nonIdempotentMethodsNotRetried(method: HTTPRequest.Method, status: HTTPResponse.Status) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, method: method, respond: StubbedResponse(status: status, headerFields: [.retryAfter: "1"])),
                NetworkStub(url, method: method, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            var actual: HTTPResponse.Status?
            do {
                _ = try await sut.request(url, method: method, body: nil) { $0 }.respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute()
            } catch let error as any HTTPError {
                actual = error.status
            }

            #expect(actual == status)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A POST answered 429 is retried when the caller opts in")
    func nonIdempotentOptIn() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/orders")
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .created
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"])),
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.post(url, body: nil)
                .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }, retryingNonIdempotentMethods: true)
                .execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Another error status passes through unchanged, without a retry", arguments: [400, 404, 500, 502, 504])
    func otherErrorStatusesPassThrough(code: Int) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = HTTPResponse.Status(code: code)
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: expected, headerFields: [.retryAfter: "0"])),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            var actual: HTTPResponse.Status?
            do {
                _ = try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute()
            } catch let error as any HTTPError {
                actual = error.status
            }

            #expect(actual == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A response with no error status is returned without a retry")
    func successPassesThrough() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let expected = Data("users".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.retryAfter: "0"], body: expected)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute()

            #expect(actual.data == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A transport failure passes through unchanged, without a retry")
    func transportFailurePassesThrough() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedFailure: TransportFailure = .notSent
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.notConnectedToInternet)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) }).execute()
            }
            let error = await #expect(throws: RESTServiceError.self) { try await execute() }

            guard case .transportFailed(let actual, _) = error else {
                Issue.record("Expected transportFailed, got \(String(describing: error))")
                return
            }
            #expect(actual == expectedFailure)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Each retry builds the request again, running the request modifier for it")
    func retryRerunsRequestModifier() async throws {
        actor Attempts {
            var count = 0

            func next() -> Int {
                count += 1
                return count
            }
        }
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let headerField = try #require(HTTPField.Name("Attempt"))
            let expectedValues: [String?] = ["1", "2"]
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"])),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let attempts = Attempts()

            _ = try await sut
                .get(url) {
                    var request = $0
                    request.headerFields[headerField] = "\(await attempts.next())"
                    return request
                }
                .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
                .execute()

            #expect(session.receivedRequests.map { $0.headerFields[headerField] } == expectedValues)
        }
    }

    @Test("A Retry-After past 2^31 seconds waits 2^31 seconds, rather than a wait a real clock can't sleep")
    func hugeRetryAfterWaitsBound() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "99999999999999999999"])),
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

    @Test("Two works built with one stored fallback closure each get the fallback's whole budget")
    func storedFallbackBuildsFreshStrategyPerWork() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 4
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests)),
                NetworkStub(url, respond: StubbedResponse()),
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            // Two attempts, so one strategy allows a single retry; a strategy shared by both works
            // would be spent by the first and decline the second's retry.
            let fallback: @Sendable () -> ExponentialBackoffStrategy<AnyClock<Duration>> = {
                ExponentialBackoffStrategy(initialDelay: .seconds(1), maxCount: 2)
            }
            let first = sut.get(url).respondToRateLimiting(fallback: fallback)
            let second = sut.get(url).respondToRateLimiting(fallback: fallback)

            let actualFirst = try await first.execute()
            let actualSecond = try await second.execute()

            #expect(actualFirst.response.status == expectedStatus)
            #expect(actualSecond.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Each execution of one work gets the retries, the fallback's budget and the immediate retry afresh")
    func eachExecutionStartsAfresh() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 6
            let expectedStatus: HTTPResponse.Status = .ok
            // Each execution: an immediate retry, a fallback retry, then the answer, so it spends
            // both of its two retries and the strategy's single backoff.
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "0"])),
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests)),
                NetworkStub(url, respond: StubbedResponse()),
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "0"])),
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let work = sut.get(url).respondToRateLimiting(retries: 2, fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1), maxCount: 2) })

            let actualFirst = try await work.execute()
            let actualSecond = try await work.execute()

            #expect(actualFirst.response.status == expectedStatus)
            #expect(actualSecond.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Cancelled before an immediate retry, the work throws CancellationError and sends no other request")
    func cancelledBeforeImmediateRetry() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "0"])),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                // The error is handled as the 429 arrives, in the task running the work, so
                // cancelling that task here cancels it between the answer and the immediate retry.
                _ = try await sut.get(url)
                    .handleEvents(receiveError: { _ in withUnsafeCurrentTask { $0?.cancel() } })
                    .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
                    .execute()
            }

            await #expect(throws: CancellationError.self) { try await execute() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Cancelling during the fallback's sleep throws CancellationError and sends no other request")
    func cancelledDuringFallbackSleep() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests)),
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

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }
}
