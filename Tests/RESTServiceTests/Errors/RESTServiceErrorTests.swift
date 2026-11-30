import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Generators
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Synchronization
import Testing
import URLMacro

@Suite("RESTService: errors", .timeLimit(.minutes(1)))
struct RESTServiceErrorTests {
    @Test("A transport failure throws transportFailed with the session's URLError code", arguments: [
        URLError.Code.timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
        .secureConnectionFailed,
    ])
    func transportFailed(code: URLError.Code) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedCode = code
            let expectedSent: Int = 1
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(code)))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let actual = await #expect(throws: RESTServiceError.self) { try await get() }

            let actualCode: URLError.Code? = if case .transportFailed(let error, _) = actual { error.code } else { nil }
            #expect(actualCode == expectedCode)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A transport failure carries the request as sent, after the request modifier ran")
    func transportFailedCarriesRequest() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedMethod: HTTPRequest.Method = .put
            let expectedField: String = "modified"
            let field = try #require(HTTPField.Name("X-Modified"))
            let session = URLSession.stubbed(NetworkStub(url, method: .put, fail: URLError(.timedOut)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func send() async throws {
                _ = try await sut.request(url, method: .get, body: nil) {
                    var request = $0
                    request.method = .put
                    request.headerFields[field] = "modified"
                    return request
                }
                .execute()
            }
            let actual = await #expect(throws: RESTServiceError.self) { try await send() }

            let actualRequest: HTTPRequest? = if case .transportFailed(_, let request) = actual { request } else { nil }
            #expect(actualRequest?.method == expectedMethod)
            #expect(actualRequest?.headerFields[field] == expectedField)
            #expect(actualRequest?.url == url)
        }
    }

    @Test("A URLError cancelled the task didn't ask for, as from an invalidated session, is a transport failure")
    func cancelledWithoutTaskCancellation() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedCode = URLError.Code.cancelled
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.cancelled)))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let actual = await #expect(throws: RESTServiceError.self) { try await get() }

            let actualCode: URLError.Code? = if case .transportFailed(let error, _) = actual { error.code } else { nil }
            #expect(actualCode == expectedCode)
        }
    }

    @Test("An answer that isn't an HTTP response throws notHTTPResponse", arguments: [
        HTTPRequest.Method.get, .head, .post,
    ])
    func notHTTPResponse(method: HTTPRequest.Method) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: RESTServiceError = .notHTTPResponse
            let expectedSent: Int = 1
            let session = URLSession.stubbed(NetworkStub(url, method: method, respondWithoutHTTP: Data("not HTTP".utf8)))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func send() async throws {
                _ = try await sut.request(url, method: method, body: nil).execute()
            }

            await #expect(throws: expected) { try await send() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("An answer without HTTP and with no body throws notHTTPResponse")
    func notHTTPResponseWithoutBody() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: RESTServiceError = .notHTTPResponse
            let session = URLSession.stubbed(NetworkStub(url, respondWithoutHTTP: Data()))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func get() async throws {
                _ = try await sut.get(url).execute()
            }

            await #expect(throws: expected) { try await get() }
        }
    }

    @Test("A retry around work cancelled in flight throws CancellationError, makes no second attempt and sends the request once")
    func retryDoesNotRetryCancellation() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedAttempts: Int = 1
            let expectedSent: Int = 1
            let gate = ResponseGate()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(), heldBy: gate))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let client = Container.RESTService(configuration)
            let attempts = Mutex(0)
            let sut = DeferredTask {
                attempts.withLock { $0 += 1 }
                return try await client.get(url).execute()
            }.retry(1)
            let execution = Task { try await sut.execute() }
            try await gate.requestReceived()

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            gate.open()
            let actualAttempts = attempts.withLock { $0 }
            #expect(actualAttempts == expectedAttempts)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A retry retries a transport failure, and the next attempt's response arrives")
    func retryRetriesTransportFailure() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = RESTServiceResponse(data: Data("users".utf8), response: HTTPResponse(status: .ok), url: url)
            let expectedSent: Int = 2
            let session = URLSession.stubbed(
                NetworkStub(url, fail: URLError(.timedOut)),
                NetworkStub(url, respond: StubbedResponse(body: expected.data))
            )
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let client = Container.RESTService(configuration)

            let actual = try await DeferredTask { try await client.get(url).execute() }.retry(1).execute()

            #expect(actual == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Any stubbed transport failure throws transportFailed with its code, for any method", .tags(.randomized))
    func transportFailedProperty() async throws {
        let codes: [URLError.Code] = [
            .timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
            .dnsLookupFailed, .badServerResponse, .resourceUnavailable, .secureConnectionFailed, .cannotLoadFromNetwork,
            .internationalRoamingOff, .dataNotAllowed, .unknown,
        ]
        let methods: [HTTPRequest.Method] = [
            .get, .head, .post, .put, .patch, .delete, .options, .trace, try #require(HTTPRequest.Method("PURGE")),
        ]
        // propertyCheck draws only each case's seed, which a failure reports; the case's values come
        // from a SwiftPRNG generator with that seed, so the seed reproduces it on every platform, with
        // `seeds` set to `Gen<UInt64>.always(<seed>)`.
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            let url = #URL("https://example.com/users")
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let method = methods[generator.integer(in: 0 ..< methods.count)]
                let expectedCode = codes[generator.integer(in: 0 ..< codes.count)]
                let session = URLSession.stubbed(NetworkStub(url, method: method, fail: URLError(expectedCode)))
                let configuration = RESTServiceConfiguration(session: session)
                let sut = Container.RESTService(configuration)

                func send() async throws {
                    _ = try await sut.request(url, method: method, body: nil).execute()
                }
                let actual = await #expect(throws: RESTServiceError.self) { try await send() }

                let actualCode: URLError.Code? = if case .transportFailed(let error, _) = actual { error.code } else { nil }
                #expect(actualCode == expectedCode)
            }
        }
    }
}
