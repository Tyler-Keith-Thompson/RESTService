// The contract every RESTServiceTransport keeps, run against the URLSession transport called
// directly, with no client in front of it: the answer carries the server's status, header fields
// and body whatever the status; the request goes out with its method, fields and body; the answer's
// URL is the one the last redirect reached; and each failure throws its own error. Another
// transport's suite is a copy of this one with each test's stubbed session and `sut` swapped for
// that transport's, and its own table of native errors in place of the URLError codes.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed, so a failure's reported input is a seed that
// reproduces it, with `seeds` set to `Gen<UInt64>.always(<seed>)`.

import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Generators
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Sampling
import Testing
import URLMacro

@Suite("URLSession transport: the transport contract", .timeLimit(.minutes(1)))
struct URLSessionTransportContractTests {
    @Test("The answer carries the response's status, header fields and body")
    func answerCarriesResponse() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let field = try #require(HTTPField.Name("X-Contract"))
            let expectedStatus: HTTPResponse.Status = .created
            let expectedFieldValue: String = "answered"
            let expectedBody = Data("users".utf8)
            let expectedURL = url
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .created, headerFields: [field: "answered"], body: expectedBody)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let actual = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users"), body: nil)

            #expect(actual.response.status == expectedStatus)
            #expect(actual.response.headerFields[field] == expectedFieldValue)
            #expect(actual.data == expectedBody)
            #expect(actual.url == expectedURL)
        }
    }

    @Test("An error status is an answer like any other, with its body", arguments: [
        HTTPResponse.Status.badRequest, .notFound, .tooManyRequests, .internalServerError, .serviceUnavailable,
    ])
    func errorStatusIsAnswer(status: HTTPResponse.Status) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedStatus = status
            let expectedBody = Data("problem".utf8)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: status, body: expectedBody)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let actual = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users"), body: nil)

            #expect(actual.response.status == expectedStatus)
            #expect(actual.data == expectedBody)
        }
    }

    @Test("An empty body comes back empty")
    func emptyBodyIsEmpty() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected = Data()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let actual = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users"), body: nil)

            #expect(actual.data == expected)
        }
    }

    @Test("The request reaches the server with its method, target, header fields and body")
    func requestReachesServer() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users?page=2")
            let field = try #require(HTTPField.Name("X-Contract"))
            let expectedMethod: HTTPRequest.Method = .post
            let expectedPath: String = "/users?page=2"
            let expectedFieldValue: String = "sent"
            let expectedBody = Data(#"{"name":"Ada"}"#.utf8)
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            _ = try await sut.send(HTTPRequest(method: .post, scheme: "https", authority: "example.com", path: "/users?page=2", headerFields: [field: "sent"]), body: expectedBody)

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.method == expectedMethod)
            #expect(actual.path == expectedPath)
            #expect(actual.headerFields[field] == expectedFieldValue)
            #expect(session.receivedBodies.first == expectedBody)
        }
    }

    @Test("A nil body and an empty one are sent alike, as no content")
    func nilAndEmptyBodySentAlike() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expected: [Data] = [Data(), Data()]
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            _ = try await sut.send(HTTPRequest(method: .post, scheme: "https", authority: "example.com", path: "/users"), body: nil)
            _ = try await sut.send(HTTPRequest(method: .post, scheme: "https", authority: "example.com", path: "/users"), body: Data())

            #expect(session.receivedBodies == expected)
        }
    }

    @Test("Every request is sent once per call: the transport neither caches an answer nor retries")
    func eachCallSendsOnce() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 2
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)
            let request = HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users")

            _ = try await sut.send(request, body: nil)
            _ = try await sut.send(request, body: nil)

            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("After a redirect, the answer's URL is the one the redirect reached, and its response is that URL's")
    func redirectedAnswerCarriesLastURL() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let location = #URL("https://example.com/people")
            let expectedURL = location
            let expectedBody = Data("people".utf8)
            let expectedSent: [String?] = ["/users", "/people"]
            let session = URLSession.stubbed(
                NetworkStub(url, to: location),
                NetworkStub(location, respond: StubbedResponse(body: expectedBody))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let actual = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users"), body: nil)

            #expect(actual.url == expectedURL)
            #expect(actual.data == expectedBody)
            #expect(session.receivedRequests.map(\.path) == expectedSent)
        }
    }

    @Test("After two redirects, the answer's URL is the second one's target")
    func twiceRedirectedAnswerCarriesLastURL() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/a")
            let middle = #URL("https://example.com/b")
            let last = #URL("https://example.com/c")
            let expectedURL = last
            let session = URLSession.stubbed(
                NetworkStub(url, redirect: .permanentRedirect, to: middle),
                NetworkStub(middle, to: last),
                NetworkStub(last, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let actual = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/a"), body: nil)

            #expect(actual.url == expectedURL)
        }
    }

    @Test("A URLError throws the TransportFailure of its category", arguments: [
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
        (.cannotLoadFromNetwork, .other),
        (.badURL, .other),
        (.cancelled, .other),
        (.unknown, .other),
    ])
    func urlErrorThrowsItsCategory(code: URLError.Code, expected: TransportFailure) async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let expectedSent: Int = 1
            let session = URLSession.stubbed(NetworkStub(url, fail: URLError(code)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            func send() async throws {
                _ = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users"), body: nil)
            }

            await #expect(throws: expected) { try await send() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("An answer that isn't an HTTP response throws notHTTPResponse")
    func notHTTPAnswerThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/users")
            let session = URLSession.stubbed(NetworkStub(url, respondWithoutHTTP: Data("bytes".utf8)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            func send() async throws {
                _ = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users"), body: nil)
            }

            await #expect(throws: RESTServiceError.notHTTPResponse) { try await send() }
        }
    }

    @Test("A request the transport can't send throws invalidRequest and sends nothing", arguments: [
        HTTPRequest(method: .connect, scheme: nil, authority: "example.com:443", path: nil),
        HTTPRequest(method: .get, scheme: "https", authority: "", path: "/users"),
        HTTPRequest(method: .options, scheme: "https", authority: "example.com", path: "*"),
    ])
    func unsendableRequestThrows(request: HTTPRequest) async throws {
        await withTestContainer {
            let expectedSent: Int = 0
            let session = URLSession.stubbed()
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            func send() async throws {
                _ = try await sut.send(request, body: nil)
            }

            await #expect(throws: RESTServiceError.invalidRequest) { try await send() }
            #expect(session.receivedRequests.count == expectedSent)
        }
    }

    @Test("Cancelling the task sending a request throws CancellationError, and the request is never answered")
    func cancellationThrowsCancellationError() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let gate = ResponseGate()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(), heldBy: gate))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)
            let sending = Task { try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users"), body: nil) }
            try await gate.requestReceived()

            sending.cancel()

            func awaitSending() async throws {
                _ = try await sending.value
            }
            await #expect(throws: CancellationError.self) { try await awaitSending() }
            gate.open()
        }
    }

    @Test("Any status, header field and body the server answers with reach the answer unchanged", .tags(.randomized))
    func answerCarriesAnyResponse() async throws {
        // Statuses URLSession hands over as they are: no 1xx, which is never a final answer, no
        // 3xx, which it may follow, no 204, 205 or 304, which have no content, and no 401 or 407,
        // which start its authentication handling.
        let statuses: [Int] = [200, 201, 202, 203, 206, 207, 400, 402, 403, 404, 405, 409, 410, 418, 422, 429, 451, 500, 501, 502, 503, 504, 599]
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let field = try #require(HTTPField.Name("X-Contract"))
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            let url = #URL("https://example.com/users")
            Container.RESTServiceURLSessionTransport.useProduction()

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let expectedStatus = HTTPResponse.Status(code: statuses[generator.integer(in: 0 ..< statuses.count)])
                let expectedFieldValue = String((0 ..< generator.integer(in: 1 ... 16)).map { _ in letters[generator.integer(in: 0 ..< letters.count)] })
                let expectedBody = Data((0 ..< generator.integer(in: 0 ... 64)).map { _ in UInt8(generator.integer(in: 0 ... 255)) })
                let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: expectedStatus, headerFields: [field: expectedFieldValue], body: expectedBody)))
                let sut = Container.RESTServiceURLSessionTransport()(session)

                let actual = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users"), body: nil)

                #expect(actual.response.status.code == expectedStatus.code)
                #expect(actual.response.headerFields[field] == expectedFieldValue)
                #expect(actual.data == expectedBody)
            }
        }
    }

    @Test("Any method with a body, header field and body the request carries reach the server unchanged", .tags(.randomized))
    func requestCarriesAnyContent() async throws {
        let methods: [HTTPRequest.Method] = [.post, .put, .patch, try #require(HTTPRequest.Method("PURGE"))]
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let field = try #require(HTTPField.Name("X-Contract"))
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            let url = #URL("https://example.com/users")
            Container.RESTServiceURLSessionTransport.useProduction()

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let expectedMethod = methods[generator.integer(in: 0 ..< methods.count)]
                let expectedFieldValue = String((0 ..< generator.integer(in: 1 ... 16)).map { _ in letters[generator.integer(in: 0 ..< letters.count)] })
                let expectedBody = Data((0 ..< generator.integer(in: 0 ... 64)).map { _ in UInt8(generator.integer(in: 0 ... 255)) })
                let session = URLSession.stubbed(NetworkStub(url, method: expectedMethod, respond: StubbedResponse()))
                let sut = Container.RESTServiceURLSessionTransport()(session)

                _ = try await sut.send(HTTPRequest(method: expectedMethod, scheme: "https", authority: "example.com", path: "/users", headerFields: [field: expectedFieldValue]), body: expectedBody)

                let actual = try #require(session.receivedRequests.first)
                #expect(actual.method == expectedMethod)
                #expect(actual.headerFields[field] == expectedFieldValue)
                #expect(session.receivedBodies.first == expectedBody)
            }
        }
    }
}
