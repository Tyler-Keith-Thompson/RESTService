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
import Mockable
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

@Suite("RESTService: retrying transport failures", .timeLimit(.minutes(1)))
struct RetryTransportFailuresTests {
    @Test("A GET that times out is sent again only once the clock has advanced past the backoff, and returns the success")
    func timedOutGetRetriedAfterBackoff() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedBeforeWait: Int = 1
            let expectedAfterWait: Int = 2
            let expected = Data("users".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(3)) }).execute() }
            // The wait has begun once the clock holds a sleep; checkSuspension throws while it does.
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            await clock.advance(by: .seconds(2))
            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.data == expected)
            #expect(session.receivedRequests.count == expectedAfterWait)
        }
    }

    @Test("The default backoff waits no more than a second before the one retry")
    func defaultBackoffWaitsAtMostOneSecond() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedBeforeWait: Int = 1
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.networkConnectionLost)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).retryTransportFailures().execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            let actualBeforeWait = session.receivedRequests.count
            await clock.advance(by: .seconds(1))
            let actual = try await execution.value

            #expect(actualBeforeWait == expectedBeforeWait)
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A POST that times out throws transportFailed unretried, as it may have been applied")
    func timedOutPostNotRetried() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/orders")
            let expectedFailure: TransportFailure = .timedOut
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, fail: URLError(.timedOut)),
                NetworkStub(url, method: .post, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.post(url, body: Data("order".utf8)).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            }
            let error = await #expect(throws: RESTServiceError.self) { try await execute() }

            let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = error { failure } else { nil }
            #expect(actualFailure == expectedFailure)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A POST that times out is sent again when the caller opts in")
    func timedOutPostRetriedWhenOptedIn() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/orders")
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .created
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, fail: URLError(.timedOut)),
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.post(url, body: Data("order".utf8))
                .retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }, retryingNonIdempotentMethods: true)
                .execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A POST whose host can't be found is sent again without opting in, as it never reached the server")
    func neverSentPostRetried() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/orders")
            let expectedSent: Int = 2
            let expectedStatus: HTTPResponse.Status = .created
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, fail: URLError(.cannotFindHost)),
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.post(url, body: Data("order".utf8)).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()

            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Each TransportFailure is retried for a GET and a POST as its category says", arguments: [
        // A failure, whether a GET that fails with it is sent again, and whether a POST is.
        (TransportFailure.notSent, true, true), (.timedOut, true, false), (.connectionLost, true, false), (.other, false, false),
    ])
    func classificationByFailure(failure: TransportFailure, retriedForGet: Bool, retriedForPost: Bool) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedGetSent: Int = retriedForGet ? 2 : 1
            let expectedPostSent: Int = retriedForPost ? 2 : 1
            let response = RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: url)
            let getTransport = MockRESTServiceTransport()
            given(getTransport)
                .send(.any, body: .any).willThrow(failure)
                .send(.any, body: .any).willReturn(response)
            let postTransport = MockRESTServiceTransport()
            given(postTransport)
                .send(.any, body: .any).willThrow(failure)
                .send(.any, body: .any).willReturn(response)
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let getClient = Container.RESTService(RESTServiceConfiguration(transport: getTransport))
            let postClient = Container.RESTService(RESTServiceConfiguration(transport: postTransport))

            _ = try? await getClient.get(url).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            _ = try? await postClient.post(url, body: Data()).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()

            verify(getTransport).send(.any, body: .any).called(.exactly(expectedGetSent))
            verify(postTransport).send(.any, body: .any).called(.exactly(expectedPostSent))
        }
    }

    @Test("Each URLError code, through the URLSession transport, is retried for a GET and a POST as its TransportFailure says", arguments: [
        // A code, whether a GET that fails with it is sent again, and whether a POST is.
        (URLError.Code.cannotFindHost, true, true), (.dnsLookupFailed, true, true), (.cannotConnectToHost, true, true),
        (.notConnectedToInternet, true, true), (.dataNotAllowed, true, true), (.internationalRoamingOff, true, true),
        (.callIsActive, true, true),
        (.timedOut, true, false), (.networkConnectionLost, true, false),
        (.badURL, false, false), (.unsupportedURL, false, false), (.cancelled, false, false),
        (.userAuthenticationRequired, false, false), (.badServerResponse, false, false),
        (.secureConnectionFailed, false, false), (.serverCertificateUntrusted, false, false),
        (.dataLengthExceedsMaximum, false, false), (.resourceUnavailable, false, false), (.unknown, false, false),
    ])
    func classification(code: URLError.Code, retriedForGet: Bool, retriedForPost: Bool) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedGetSent: Int = retriedForGet ? 2 : 1
            let expectedPostSent: Int = retriedForPost ? 2 : 1
            let getSession = URLSession.stubbed(
                NetworkStub(url, fail: URLError(code)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let postSession = URLSession.stubbed(
                NetworkStub(url, method: .post, fail: URLError(code)),
                NetworkStub(url, method: .post, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let getClient = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(getSession)))
            let postClient = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(postSession)))

            _ = try? await getClient.get(url).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            _ = try? await postClient.post(url, body: Data()).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()

            #expect(getSession.receivedRequests.count == expectedGetSent)
            #expect(postSession.receivedRequests.count == expectedPostSent)
        }
    }

    @Test("A request with an idempotent method is sent again after a timeout", arguments: [
        HTTPRequest.Method.get, .head, .options, .trace, .put, .delete,
    ])
    func idempotentMethodsRetried(method: HTTPRequest.Method) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 2
            let session = URLSession.stubbed(
                NetworkStub(url, method: method, fail: URLError(.timedOut)),
                NetworkStub(url, method: method, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await sut.request(url, method: method, body: nil) { $0 }.retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    // "PURGE" is a valid token, so the extension method's initializer never returns nil.
    @Test("A request with a method that isn't idempotent throws its timeout unretried", arguments: [
        HTTPRequest.Method.post, .patch, HTTPRequest.Method("PURGE")!,
    ])
    func nonIdempotentMethodsNotRetried(method: HTTPRequest.Method) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, method: method, fail: URLError(.networkConnectionLost)),
                NetworkStub(url, method: method, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.request(url, method: method, body: nil) { $0 }.retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            }
            await #expect(throws: RESTServiceError.self) { try await execute() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A 408 to a GET is sent again, and returns the success")
    func requestTimeoutGetRetried() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 2
            let expected = Data("users".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .requestTimeout)),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.get(url).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()

            #expect(actual.data == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A 408 to a POST throws HTTPClientError.requestTimeout unretried, and is sent again when the caller opts in", arguments: [false, true])
    func requestTimeoutPost(retryingNonIdempotentMethods: Bool) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/orders")
            let expectedSent: Int = retryingNonIdempotentMethods ? 2 : 1
            let expectedStatus: HTTPResponse.Status = retryingNonIdempotentMethods ? .created : .requestTimeout
            let session = URLSession.stubbed(
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .requestTimeout)),
                NetworkStub(url, method: .post, respond: StubbedResponse(status: .created))
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual: HTTPResponse.Status?
            do {
                actual = try await sut.post(url, body: Data())
                    .retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }, retryingNonIdempotentMethods: retryingNonIdempotentMethods)
                    .execute()
                    .response.status
            } catch let error as HTTPClientError {
                actual = error.status
            }

            #expect(actual == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Once the retries are spent, the last failure is thrown")
    func throwsLastErrorAfterLimit() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 3
            let expectedFailure: TransportFailure = .notSent
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, fail: URLError(.networkConnectionLost)),
                NetworkStub(url, fail: URLError(.cannotConnectToHost)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).retryTransportFailures(retries: 2, backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            }
            let error = await #expect(throws: RESTServiceError.self) { try await execute() }

            let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = error { failure } else { nil }
            #expect(actualFailure == expectedFailure)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("With no retries, a timeout is thrown at once")
    func zeroRetries() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).retryTransportFailures(retries: 0, backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            }
            await #expect(throws: RESTServiceError.self) { try await execute() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("By default the work retries once, so a failed retry is not retried")
    func defaultRetries() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 2
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            }
            await #expect(throws: RESTServiceError.self) { try await execute() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("When the backoff strategy declines, the failure is thrown though retries remain")
    func backoffDeclining() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                // ExponentialBackoffStrategy counts attempts, so one attempt allows no retry.
                _ = try await sut.get(url).retryTransportFailures(retries: 3, backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1), maxCount: 1) }).execute()
            }
            await #expect(throws: RESTServiceError.self) { try await execute() }

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Cancelling during the wait throws CancellationError and sends no other request")
    func cancelledDuringWait() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse())
            )
            let clock = TestClock()
            Container.RESTServiceClock.register { AnyClock(clock) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(3)) }).execute() }
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Cancelling while the request is in flight throws CancellationError and sends no other request")
    func cancelledDuringRequest() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let gate = ResponseGate()
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut), heldBy: gate),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            let execution = Task { try await sut.get(url).retryTransportFailures(retries: 3, backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute() }
            try await gate.requestReceived()

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A request that can't be sent throws invalidRequest at once, sending nothing")
    func invalidRequestPassesThrough() async throws {
        await withTestContainer {
            let url = #URL("users")
            let expected: RESTServiceError = .invalidRequest
            let expectedSent: Int = 0
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).retryTransportFailures(retries: 3, backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            }
            let actual = await #expect(throws: RESTServiceError.self) { try await execute() }

            #expect(actual == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("An answer that isn't an HTTP response throws notHTTPResponse unretried")
    func notHTTPResponsePassesThrough() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: RESTServiceError = .notHTTPResponse
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respondWithoutHTTP: Data()),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(url).retryTransportFailures(retries: 3, backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            }
            let actual = await #expect(throws: RESTServiceError.self) { try await execute() }

            #expect(actual == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Another error status passes through unchanged, without a retry", arguments: [400, 404, 429, 500, 502, 503, 504])
    func otherErrorStatusesPassThrough(code: Int) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedStatus = HTTPResponse.Status(code: code)
            let expectedSent: Int = 1
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: expectedStatus)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            var actual: HTTPResponse.Status?
            do {
                _ = try await sut.get(url).retryTransportFailures(retries: 3, backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()
            } catch let error as any HTTPError {
                actual = error.status
            }

            #expect(actual == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A failure carrying no request is retried after a timeout only when the caller opts in, and when never sent regardless", arguments: [
        // The failure, whether the caller opts in, and the attempts expected.
        (TransportFailure.timedOut, false, 1), (.timedOut, true, 2), (.notSent, false, 2),
    ])
    func failureWithoutRequest(failure: TransportFailure, retryingNonIdempotentMethods: Bool, expectedAttempts: Int) async {
        actor Attempts {
            var count = 0

            func next() -> Int {
                count += 1
                return count
            }
        }
        await withTestContainer {
            let attempts = Attempts()
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            // The work a mock of the client returns, failing first with a constant carrying no request.
            let sut = DeferredTask<RESTServiceResponse> {
                guard await attempts.next() > 1 else { throw RESTServiceError.transportFailed(failure) }
                return RESTServiceResponse(data: Data(), response: HTTPResponse(status: .ok), url: #URL("https://api.example.com/resource"))
            }

            _ = try? await sut
                .retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }, retryingNonIdempotentMethods: retryingNonIdempotentMethods)
                .execute()

            #expect(await attempts.count == expectedAttempts)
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
                NetworkStub(url, fail: URLError(.timedOut)),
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
                .retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) })
                .execute()

            let actual = session.receivedRequests.map { $0.headerFields[headerField] }
            #expect(actual == expectedValues)
        }
    }

    @Test("Each execution of one work gets the retries and a backoff strategy afresh")
    func eachExecutionStartsAfresh() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 4
            let expectedStatus: HTTPResponse.Status = .ok
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse()),
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse())
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            // Two attempts, so a strategy shared between the executions would decline the second's retry.
            let work = sut.get(url).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1), maxCount: 2) })

            let first = try await work.execute()
            let second = try await work.execute()

            #expect(first.response.status == expectedStatus)
            #expect(second.response.status == expectedStatus)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Stacked with respondToRateLimiting in either order, a 429 and a timeout are both retried", arguments: [true, false])
    func stackedWithRateLimiting(rateLimitingInside: Bool) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 3
            let expected = Data("users".utf8)
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(status: .tooManyRequests, headerFields: [.retryAfter: "1"])),
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse(body: expected))
            )
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = if rateLimitingInside {
                try await sut.get(url)
                    .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) })
                    .retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) })
                    .execute()
            } else {
                try await sut.get(url)
                    .retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) })
                    .respondToRateLimiting(fallback: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) })
                    .execute()
            }

            #expect(actual.data == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Each retry logs an info record with the method, host and cause, and nothing at error", arguments: [
        (StubbedResponse?.none, URLError.Code.timedOut, "timedOut"), (.none, .cannotFindHost, "notSent"), (.none, .networkConnectionLost, "connectionLost"),
        (StubbedResponse(status: .requestTimeout), .unknown, "requestTimeout"),
    ])
    func retryLogsInfo(response: StubbedResponse?, code: URLError.Code, expectedCause: String) async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let logs = RecordedLogs()
            let expectedMessage: String = "Retrying a request after a transport failure"
            let expectedMetadata: Logger.Metadata = ["method": "GET", "host": "api.example.com", "cause": .string(expectedCause)]
            let expectedInfoCount: Int = 1
            let first = response.map { NetworkStub(url, respond: $0) } ?? NetworkStub(url, fail: URLError(code))
            let session = URLSession.stubbed(first, NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try await sut.get(url).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()

            let actual = logs.records.filter { $0.level == .info }
            #expect(actual.count == expectedInfoCount)
            #expect(actual.first?.message == expectedMessage)
            #expect(actual.first?.metadata == expectedMetadata)
            #expect(!logs.records.contains { $0.level >= .error })
        }
    }

    @Test("Giving up logs no record of its own, and nothing at error")
    func givingUpLogsNothing() async throws {
        await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let logs = RecordedLogs()
            let expectedInfoCount: Int = 1
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.timedOut)))
            Container.RESTServiceClock.register { AnyClock(ImmediateClock()) }
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { logs.logger() }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            _ = try? await sut.get(url).retryTransportFailures(backoff: { ExponentialBackoffStrategy(initialDelay: .seconds(1)) }).execute()

            #expect(logs.records.filter { $0.level == .info }.count == expectedInfoCount)
            #expect(!logs.records.contains { $0.level >= .error })
        }
    }
}
