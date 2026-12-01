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
import Testing
import URLMacro

@Suite("URLSession transport: failures", .timeLimit(.minutes(1)))
struct URLSessionTransportFailureTests {
    @Test("A URLError code becomes its TransportFailure, carried by transportFailed with the request sent once", arguments: [
        (URLError.Code.cannotFindHost, TransportFailure.notSent),
        (.dnsLookupFailed, .notSent),
        (.cannotConnectToHost, .notSent),
        (.notConnectedToInternet, .notSent),
        (.dataNotAllowed, .notSent),
        (.internationalRoamingOff, .notSent),
        (.callIsActive, .notSent),
        (.timedOut, .timedOut),
        (.networkConnectionLost, .connectionLost),
        (.secureConnectionFailed, .other),
        (.badServerResponse, .other),
        (.resourceUnavailable, .other),
        (.badURL, .other),
        (.unknown, .other),
    ])
    func codeBecomesFailure(code: URLError.Code, expected: TransportFailure) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(code)))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let actual = await #expect(throws: RESTServiceError.self) { try await get() }

            let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = actual { failure } else { nil }
            #expect(actualFailure == expected)
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("A URLError cancelled the task didn't ask for, as from an invalidated session, is transportFailed(.other)")
    func cancelledWithoutTaskCancellation() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = TransportFailure.other
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.cancelled)))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let actual = await #expect(throws: RESTServiceError.self) { try await get() }

            let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = actual { failure } else { nil }
            #expect(actualFailure == expected)
        }
    }

    @Test("The transport called directly throws the bare TransportFailure, not transportFailed")
    func transportThrowsBareFailure() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.timedOut)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport(session)

            func send() async throws {
                _ = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users"), body: nil)
            }

            await #expect(throws: TransportFailure.timedOut) { try await send() }
        }
    }

    @Test("Any stubbed URLError throws transportFailed with the failure the reference mapping gives, for any method", .tags(.randomized))
    func codeBecomesFailureProperty() async throws {
        let codes: [URLError.Code] = [
            .timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
            .dnsLookupFailed, .badServerResponse, .resourceUnavailable, .secureConnectionFailed, .cannotLoadFromNetwork,
            .internationalRoamingOff, .dataNotAllowed, .callIsActive, .badURL, .unknown,
        ]
        let methods: [HTTPRequest.Method] = [
            .get, .head, .post, .put, .patch, .delete, .options, .trace, try #require(HTTPRequest.Method("PURGE")),
        ]
        // The naive reference: the codes Apple documents as no connection made are never sent.
        func reference(_ code: URLError.Code) -> TransportFailure {
            let notSent: [URLError.Code] = [
                .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .notConnectedToInternet, .dataNotAllowed,
                .internationalRoamingOff, .callIsActive,
            ]
            if notSent.contains(code) { return .notSent }
            if code == .timedOut { return .timedOut }
            if code == .networkConnectionLost { return .connectionLost }
            return .other
        }
        // propertyCheck draws only each case's seed, which a failure reports; the case's values come
        // from a SwiftPRNG generator with that seed, so the seed reproduces it on every platform, with
        // `seeds` set to `Gen<UInt64>.always(<seed>)`.
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            let url = #URL("https://example.com/users")
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let method = methods[generator.integer(in: 0 ..< methods.count)]
                let code = codes[generator.integer(in: 0 ..< codes.count)]
                let expected = reference(code)
                let session = URLSession.stubbed(NetworkStub(url, method: method, fail: URLError(code)))
                let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

                func send() async throws {
                    _ = try await sut.request(url, method: method, body: nil).execute()
                }
                let actual = await #expect(throws: RESTServiceError.self) { try await send() }

                let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = actual { failure } else { nil }
                #expect(actualFailure == expected)
            }
        }
    }
}
