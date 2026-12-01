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

@Suite("RESTServiceError: description", .timeLimit(.minutes(1)))
struct RESTServiceErrorDescriptionTests {
    @Test("A thrown transport failure's description holds neither the URL's path nor its query")
    func transportFailedHidesPathAndQuery() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/accounts/path-marker-4417?email=query-marker-9023")
            let pathMarker: String = "path-marker-4417"
            let queryMarker: String = "query-marker-9023"
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.timedOut)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func send() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: RESTServiceError.self) { try await send() }

            let interpolated = error.map { "\($0)" } ?? ""
            let described = error.map { String(describing: $0) } ?? ""
            let reflected = error.map { String(reflecting: $0) } ?? ""
            #expect(!interpolated.contains(pathMarker))
            #expect(!interpolated.contains(queryMarker))
            #expect(!described.contains(pathMarker))
            #expect(!described.contains(queryMarker))
            #expect(!reflected.contains(pathMarker))
            #expect(!reflected.contains(queryMarker))
        }
    }

    @Test("A thrown transport failure's description is its case, its failure and the method")
    func transportFailedNamesCodeAndMethod() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: String = "RESTServiceError.transportFailed(timedOut, GET)"
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.timedOut)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func send() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: RESTServiceError.self) { try await send() }

            let actual = error.map { "\($0)" }
            #expect(actual == expected)
        }
    }

    @Test("A transport failure without a request is described by its case and failure alone")
    func transportFailedWithoutRequest() {
        let sut = RESTServiceError.transportFailed(.notSent)
        let expected: String = "RESTServiceError.transportFailed(notSent)"

        let actual = sut.description

        #expect(actual == expected)
    }

    @Test("notHTTPResponse is described by its case alone")
    func notHTTPResponse() {
        let sut = RESTServiceError.notHTTPResponse
        let expected: String = "RESTServiceError.notHTTPResponse"

        let actual = "\(sut)"

        #expect(actual == expected)
    }

    @Test("invalidRequest is described by its case alone")
    func invalidRequest() {
        let sut = RESTServiceError.invalidRequest
        let expected: String = "RESTServiceError.invalidRequest"

        let actual = "\(sut)"

        #expect(actual == expected)
    }

    @Test("Any transport failure is described by its failure and its request's method, and never its URL", .tags(.randomized))
    func transportFailedProperty() async throws {
        let failures: [TransportFailure] = [.notSent, .timedOut, .connectionLost, .other]
        let methods: [HTTPRequest.Method] = [
            .get, .head, .post, .put, .patch, .delete, .options, .trace, try #require(HTTPRequest.Method("PURGE")),
        ]
        // propertyCheck draws only each case's seed, which a failure reports; the case's values come
        // from a SwiftPRNG generator with that seed, so the seed reproduces it on every platform, with
        // `seeds` set to `Gen<UInt64>.always(<seed>)`.
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 100, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let failure = failures[generator.integer(in: 0 ..< failures.count)]
            let method = methods[generator.integer(in: 0 ..< methods.count)]
            let marker = generator.integer(in: 100_000 ... 999_999)
            let url = #URL("https://example.com")
                .appending(path: "m\(marker)")
                .appending(queryItems: [URLQueryItem(name: "q", value: "n\(marker)")])
            let sut = RESTServiceError.transportFailed(failure, request: HTTPRequest(method: method, url: url))
            // The naive reference: the case, then the failure's name and the method, joined by a comma.
            let expected = "RESTServiceError.transportFailed(" + String(describing: failure) + ", " + method.rawValue + ")"

            let actual = "\(sut)"

            #expect(actual == expected)
            #expect(!actual.contains(String(marker)))
        }
    }
}
