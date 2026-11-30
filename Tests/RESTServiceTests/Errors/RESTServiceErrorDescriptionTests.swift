import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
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
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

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

    @Test("A thrown transport failure's description is its case, its URLError code and the method")
    func transportFailedNamesCodeAndMethod() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: String = "RESTServiceError.transportFailed(-1001, GET)"
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(.timedOut)))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func send() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: RESTServiceError.self) { try await send() }

            let actual = error.map { "\($0)" }
            #expect(actual == expected)
        }
    }

    @Test("A transport failure without a request is described by its case and code alone")
    func transportFailedWithoutRequest() {
        let sut = RESTServiceError.transportFailed(URLError(.notConnectedToInternet))
        let expected: String = "RESTServiceError.transportFailed(-1009)"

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

    @Test("Any transport failure is described by its code and its request's method, and never its URL", .tags(.randomized))
    func transportFailedProperty() async throws {
        let codes: [URLError.Code] = [
            .timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
            .secureConnectionFailed, .unknown,
        ]
        let methods: [HTTPRequest.Method] = [
            .get, .head, .post, .put, .patch, .delete, .options, .trace, try #require(HTTPRequest.Method("PURGE")),
        ]
        let code = Gen.int(in: 0 ... codes.count - 1)
        let method = Gen.int(in: 0 ... methods.count - 1)
        let marker = Gen.int(in: 100_000 ... 999_999)

        await propertyCheck(count: 100, input: code, method, marker) { code, method, marker in
            let code = codes[code]
            let method = methods[method]
            let url = #URL("https://example.com")
                .appending(path: "m\(marker)")
                .appending(queryItems: [URLQueryItem(name: "q", value: "n\(marker)")])
            let failure = URLError(code, userInfo: [NSURLErrorFailingURLErrorKey: url])
            let sut = RESTServiceError.transportFailed(failure, request: HTTPRequest(method: method, url: url))
            // The naive reference: the case, then the code's number and the method, joined by a comma.
            let expected = "RESTServiceError.transportFailed(" + String(code.rawValue) + ", " + method.rawValue + ")"

            let actual = "\(sut)"

            #expect(actual == expected)
            #expect(!actual.contains(String(marker)))
        }
    }
}
