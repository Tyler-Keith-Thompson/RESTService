// RESTService's operators chained onto a generated client's call: each retry runs the operation
// again, so the generated client sends the request afresh, and the waits run on the test clock.

import Afluent
import AfluentTesting
import Clocks
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import OpenAPIRuntime
import RESTService
import RESTServiceOpenAPI
import Synchronization
import Testing
import URLMacro

@Suite("RESTServiceOpenAPI: RESTService's operators on a generated client's call", .timeLimit(.minutes(1)))
struct OpenAPIOperatorsTests {
    @Test("A 429 with Retry-After: 5 is sent again by respondToRateLimiting only once the clock has advanced 5 seconds")
    func rateLimitedCallRetriedAfterRetryAfter() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let answered = #URL("https://api.example.com/v1/users/42")
            let expectedBeforeWait: Int = 1
            let expectedAfterWait: Int = 2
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
                    guard attempt > 1 else {
                        return RESTServiceStreamedResponse(response: HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: "5"]), body: HTTPBody(), url: answered)
                    }
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                        body: HTTPBody(#"{"id":42,"name":"Ada"}"#),
                        url: answered
                    )
                }
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            let execution = Task {
                try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }
                    .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(100)) })
                    .tryMap { try $0.ok.body.json }
                    .execute()
            }
            // The wait has begun once the clock holds a sleep; checkSuspension throws while it does.
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(4))
            let actualBeforeWait = sent.withLock { $0 }
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual == expected)
            #expect(sent.withLock { $0 } == expectedAfterWait)
        }
    }

    @Test("A GET that times out is sent again by retryTransportFailures only once the clock has advanced past the backoff")
    func timedOutCallRetriedAfterBackoff() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let answered = #URL("https://api.example.com/v1/users/42")
            let expectedBeforeWait: Int = 1
            let expectedAfterWait: Int = 2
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
                    guard attempt > 1 else { throw TransportFailure.timedOut }
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]),
                        body: HTTPBody(#"{"id":42,"name":"Ada"}"#),
                        url: answered
                    )
                }
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            let execution = Task {
                try await DeferredTask(sut) { try await $0.getUser(path: .init(id: 42)) }
                    .retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(3)) })
                    .tryMap { try $0.ok.body.json }
                    .execute()
            }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(2))
            let actualBeforeWait = sent.withLock { $0 }
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual == expected)
            #expect(sent.withLock { $0 } == expectedAfterWait)
        }
    }

    @Test("A POST that times out isn't sent again by retryTransportFailures, as its method isn't idempotent")
    func timedOutPostNotRetried() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let expectedSent: Int = 1
            let sent = Mutex(0)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    sent.withLock { $0 += 1 }
                    throw TransportFailure.timedOut
                }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            func execute() async throws {
                _ = try await DeferredTask(sut) { try await $0.uploadFile(body: .binary(HTTPBody("a,b"))) }
                    .retryTransportFailures()
                    .execute()
            }

            await #expect(throws: RESTServiceError.self) { try await execute() }
            #expect(sent.withLock { $0 } == expectedSent)
        }
    }

    // The first attempt answers a 500 whose body the server sends only after reading the whole
    // upload, then loses the connection partway through that body: the client reads a 5xx's body
    // for its error inside the call, so the upload has been read before the retry starts, with no
    // gate, and the lost connection reaches the operator as transportFailed(connectionLost).
    @Test("A POST whose body the closure makes from Data is sent again in full by retryTransportFailures(retryingNonIdempotentMethods: true) after a lost connection")
    func uploadFromDataResentInFullAfterConnectionLost() async throws {
        try await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let answered = #URL("https://api.example.com/v1/files")
            let payload = Data("first,second".utf8)
            let expectedFirst: Data = payload
            let expectedRetried: Data = payload
            let expectedLocation: String = "/v1/files/1"
            let expectedAttempts: Int = 2
            let attempts = Mutex(0)
            let firstReceived = Mutex<Data?>(nil)
            // Sent once the retry's transport has read the request body to its end.
            let retriedReceived = SingleValueSubject<Data>()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, body in
                    let upload = body ?? HTTPBody()
                    let attempt = attempts.withLock { attempts in
                        attempts += 1
                        return attempts
                    }
                    guard attempt > 1 else {
                        let answer = AsyncThrowingStream<HTTPBody.ByteChunk, any Error>(unfolding: {
                            let read = try await Data(collecting: upload, upTo: .max)
                            firstReceived.withLock { $0 = read }
                            throw TransportFailure.connectionLost
                        })
                        return RESTServiceStreamedResponse(response: HTTPResponse(status: .internalServerError), body: HTTPBody(answer, length: .unknown), url: answered)
                    }
                    Task {
                        do {
                            let read = try await Data(collecting: upload, upTo: .max)
                            try? retriedReceived.send(read)
                        } catch {
                            try? retriedReceived.send(error: error)
                        }
                    }
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .created, headerFields: [.location: expectedLocation]), body: HTTPBody(), url: answered)
                }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)

            let actual = try await DeferredTask(sut) { try await $0.uploadFile(body: .binary(HTTPBody(payload))).created.headers.location }
                .retryTransportFailures(retryingNonIdempotentMethods: true)
                .execute()
            let actualRetried = try await retriedReceived.execute()

            #expect(actual == expectedLocation)
            #expect(firstReceived.withLock { $0 } == expectedFirst)
            #expect(actualRetried == expectedRetried)
            #expect(attempts.withLock { $0 } == expectedAttempts)
        }
    }

    // As above, the first attempt reads the whole upload, then loses the connection. The retry's
    // transport fails with the error its request body throws, as RESTServiceTransport says a
    // transport does: here it answers a 500 whose body the server sends only after reading the
    // upload, so the client's read of it for the error throws that error. HTTPBody's error for a
    // second iteration is private to OpenAPIRuntime, so it is matched by its type's name.
    @Test("An HTTPBody iterated only once, made outside the closure, fails retryTransportFailures' retry with ClientError around HTTPBody's second-iteration error")
    func singleIterationUploadFailsRetry() async throws {
        await withTestContainer {
            let serverURL = #URL("https://api.example.com/v1")
            let answered = #URL("https://api.example.com/v1/files")
            let expectedFirst: Data = Data("a,b".utf8)
            let expectedUnderlyingError: String = "TooManyIterationsError"
            let expectedAttempts: Int = 2
            let attempts = Mutex(0)
            let firstReceived = Mutex<Data?>(nil)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, body in
                    let upload = body ?? HTTPBody()
                    let attempt = attempts.withLock { attempts in
                        attempts += 1
                        return attempts
                    }
                    let answer = AsyncThrowingStream<HTTPBody.ByteChunk, any Error>(unfolding: {
                        let read = try await Data(collecting: upload, upTo: .max)
                        guard attempt > 1 else {
                            firstReceived.withLock { $0 = read }
                            throw TransportFailure.connectionLost
                        }
                        return nil
                    })
                    return RESTServiceStreamedResponse(response: HTTPResponse(status: .internalServerError), body: HTTPBody(answer, length: .unknown), url: answered)
                }
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Client(serverURL: serverURL, transport: RESTServiceConfiguration(transport: transport).openAPITransport)
            let upload = HTTPBody(Array("a,b".utf8), length: .known(3), iterationBehavior: .single)

            func execute() async throws {
                _ = try await DeferredTask(sut) { try await $0.uploadFile(body: .binary(upload)).created }
                    .retryTransportFailures(retryingNonIdempotentMethods: true)
                    .execute()
            }

            let error = await #expect(throws: ClientError.self) { try await execute() }
            #expect(error.map { String(describing: type(of: $0.underlyingError)) } == expectedUnderlyingError)
            #expect(firstReceived.withLock { $0 } == expectedFirst)
            #expect(attempts.withLock { $0 } == expectedAttempts)
        }
    }
}
