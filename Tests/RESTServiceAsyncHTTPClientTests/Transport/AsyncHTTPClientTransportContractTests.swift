// The contract every RESTServiceTransport keeps (RESTServiceURLSessionTests'
// URLSessionTransportContractTests), run against the AsyncHTTPClient transport called directly,
// with no client in front of it, over an HTTPClient that reaches an HTTP1TestServer on a Unix
// domain socket. The server answers only when the test writes the answer, so each test sends from
// a task of its own and answers it. A response that comes before another request carries
// `Connection: close`, so the next request comes on a connection of its own, which the test
// accepts, rather than on one AsyncHTTPClient may or may not have taken back yet.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed, so a failure's reported input is a seed that
// reproduces it, with `seeds` set to `Gen<UInt64>.always(<seed>)`.

import AsyncHTTPClient
import DependencyInjection
import Foundation
import Generators
import HTTPTypes
import NIOCore
import NIOHTTP1
import PropertyBased
import RESTServiceAsyncHTTPClient
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("AsyncHTTPClient transport: the transport contract", .timeLimit(.minutes(1)))
struct AsyncHTTPClientTransportContractTests {
    @Test("The answer carries the response's status, header fields and body, and the URL it was sent to")
    func answerCarriesResponse() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let field = try #require(HTTPField.Name("X-Contract"))
                    let expectedStatus: HTTPResponse.Status = .created
                    let expectedFieldValue: String = "answered"
                    let expectedBody = Data("users".utf8)
                    let expectedURL = url
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: .created, headers: ["X-Contract": "answered"], body: expectedBody)
                    let actual = try await sending.value

                    #expect(actual.response.status == expectedStatus)
                    #expect(actual.response.headerFields[field] == expectedFieldValue)
                    #expect(actual.data == expectedBody)
                    #expect(actual.url == expectedURL)
                }
            }
        }
    }

    @Test("An error status is an answer like any other, with its body", arguments: [
        HTTPResponseStatus.badRequest, .notFound, .tooManyRequests, .internalServerError, .serviceUnavailable,
    ])
    func errorStatusIsAnswer(status: HTTPResponseStatus) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expectedStatus = HTTPResponse.Status(code: Int(status.code))
                    let expectedBody = Data("problem".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: status, body: expectedBody)
                    let actual = try await sending.value

                    #expect(actual.response.status == expectedStatus)
                    #expect(actual.data == expectedBody)
                }
            }
        }
    }

    @Test("An empty body comes back empty")
    func emptyBodyIsEmpty() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected = Data()
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond()
                    let actual = try await sending.value

                    #expect(actual.data == expected)
                }
            }
        }
    }

    @Test("A body the server writes in several parts comes back whole")
    func bodyInPartsComesBackWhole() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected = Data("first,second".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Transfer-Encoding": "chunked"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "first,"))))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "second"))))
                    try await connection.write(.end(nil))
                    let actual = try await sending.value

                    #expect(actual.data == expected)
                }
            }
        }
    }

    @Test("The request reaches the server with its method, target, header fields and body")
    func requestReachesServer() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users?page=2"))
                    let field = try #require(HTTPField.Name("X-Contract"))
                    let expectedMethod: HTTPMethod = .POST
                    let expectedTarget: String = "/users?page=2"
                    let expectedFieldValue: String = "sent"
                    let expectedBody = Data(#"{"name":"Ada"}"#.utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .post, url: url, headerFields: [field: "sent"]), body: expectedBody) }
                    let connection = try await server.accept()
                    let actual = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await sending.value

                    #expect(actual.head.method == expectedMethod)
                    #expect(actual.head.uri == expectedTarget)
                    #expect(actual.head.headers["X-Contract"] == [expectedFieldValue])
                    #expect(actual.body == expectedBody)
                }
            }
        }
    }

    @Test("A nil body and an empty one are sent alike, as no content")
    func nilAndEmptyBodySentAlike() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expectedBody = Data()
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sendingNil = Task { try await sut.send(HTTPRequest(method: .post, url: url), body: nil) }
                    let first = try await server.accept()
                    let nilRequest = try await first.receiveRequest()
                    try await first.respond(headers: ["Connection": "close"])
                    _ = try await sendingNil.value
                    let sendingEmpty = Task { try await sut.send(HTTPRequest(method: .post, url: url), body: Data()) }
                    let second = try await server.accept()
                    let emptyRequest = try await second.receiveRequest()
                    try await second.respond()
                    _ = try await sendingEmpty.value

                    #expect(nilRequest.body == expectedBody)
                    #expect(emptyRequest.body == expectedBody)
                    #expect(nilRequest.head.headers["Content-Length"] == emptyRequest.head.headers["Content-Length"])
                    #expect(nilRequest.head.headers["Transfer-Encoding"] == emptyRequest.head.headers["Transfer-Encoding"])
                }
            }
        }
    }

    @Test("Every request is sent once per call: the transport neither caches an answer nor retries")
    func eachCallSendsOnce() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expectedTarget: String = "/users"
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let request = HTTPRequest(method: .get, url: url)

                    let sendingFirst = Task { try await sut.send(request, body: nil) }
                    let first = try await server.accept()
                    let firstRequest = try await first.receiveRequest()
                    try await first.respond(headers: ["Connection": "close"])
                    _ = try await sendingFirst.value
                    let sendingSecond = Task { try await sut.send(request, body: nil) }
                    let second = try await server.accept()
                    let secondRequest = try await second.receiveRequest()
                    try await second.respond(headers: ["Connection": "close"])
                    _ = try await sendingSecond.value

                    #expect(firstRequest.head.uri == expectedTarget)
                    #expect(secondRequest.head.uri == expectedTarget)
                    // Each connection carried its one request, and the client closed it after.
                    await #expect(throws: HTTP1TestServer.Closed()) { _ = try await first.receive() }
                    await #expect(throws: HTTP1TestServer.Closed()) { _ = try await second.receive() }
                }
            }
        }
    }

    @Test("After a redirect the transport follows, the answer's URL is the one the redirect reached, and its response is that URL's")
    func redirectedAnswerCarriesLastURL() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expectedURL = try #require(server.url("/people"))
                    let expectedBody = Data("people".utf8)
                    let expectedSent: [String] = ["/users", "/people"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let first = try await server.accept()
                    let redirected = try await first.receiveRequest()
                    try await first.respond(status: .found, headers: ["Location": "/people", "Connection": "close"])
                    let second = try await server.accept()
                    let followed = try await second.receiveRequest()
                    try await second.respond(body: expectedBody)
                    let actual = try await sending.value

                    #expect(actual.url == expectedURL)
                    #expect(actual.data == expectedBody)
                    #expect([redirected.head.uri, followed.head.uri] == expectedSent)
                }
            }
        }
    }

    @Test("After two redirects, the answer's URL is the second one's target")
    func twiceRedirectedAnswerCarriesLastURL() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/a"))
                    let expectedURL = try #require(server.url("/c"))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let first = try await server.accept()
                    _ = try await first.receiveRequest()
                    try await first.respond(status: .permanentRedirect, headers: ["Location": "/b", "Connection": "close"])
                    let second = try await server.accept()
                    _ = try await second.receiveRequest()
                    try await second.respond(status: .found, headers: ["Location": "/c", "Connection": "close"])
                    let third = try await server.accept()
                    _ = try await third.receiveRequest()
                    try await third.respond()
                    let actual = try await sending.value

                    #expect(actual.url == expectedURL)
                }
            }
        }
    }

    @Test("A redirect the transport is configured not to follow is the answer, from the URL the request was sent to")
    func unfollowedRedirectIsAnswer() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expectedStatus: HTTPResponse.Status = .found
                    let expectedLocation: String = "/people"
                    let expectedURL = url
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 0)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: .found, headers: ["Location": "/people"])
                    let actual = try await sending.value

                    #expect(actual.response.status == expectedStatus)
                    #expect(actual.response.headerFields[.location] == expectedLocation)
                    #expect(actual.url == expectedURL)
                }
            }
        }
    }

    @Test("A request the transport can't send throws invalidRequest, and the server's first request is the next one sent", arguments: [
        HTTPRequest(method: .connect, scheme: nil, authority: "example.com:443", path: nil),
        HTTPRequest(method: .get, scheme: "http+unix", authority: "", path: "/users"),
        HTTPRequest(method: .options, scheme: "http+unix", authority: "%2Ftmp%2Fnone.sock", path: "*"),
        HTTPRequest(method: .get, scheme: "ftp", authority: "example.com", path: "/users"),
        HTTPRequest(method: .get, scheme: nil, authority: "example.com", path: "/users"),
        HTTPRequest(method: .get, scheme: "http+unix", authority: "%2Ftmp%2Fnone.sock", path: nil),
    ])
    func unsendableRequestThrows(request: HTTPRequest) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/next"))
                    let expectedTarget: String = "/next"
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    func send() async throws {
                        _ = try await sut.send(request, body: nil)
                    }
                    await #expect(throws: RESTServiceError.invalidRequest) { try await send() }

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    let actual = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await sending.value
                    #expect(actual.head.uri == expectedTarget)
                }
            }
        }
    }

    @Test("A request with a body AsyncHTTPClient refuses, or a field value it refuses, throws invalidRequest and sends nothing")
    func refusedContentThrows() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let next = try #require(server.url("/next"))
                    let field = try #require(HTTPField.Name("X-Contract"))
                    let expectedTarget: String = "/next"
                    let traceWithBody = HTTPRequest(method: .trace, url: url)
                    let controlCharacter = HTTPRequest(method: .get, url: url, headerFields: HTTPFields([HTTPField(name: field, lenientValue: Array("a\u{1}b".utf8))]))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    func sendTrace() async throws {
                        _ = try await sut.send(traceWithBody, body: Data("echo".utf8))
                    }
                    func sendControlCharacter() async throws {
                        _ = try await sut.send(controlCharacter, body: nil)
                    }
                    await #expect(throws: RESTServiceError.invalidRequest) { try await sendTrace() }
                    await #expect(throws: RESTServiceError.invalidRequest) { try await sendControlCharacter() }

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: next), body: nil) }
                    let connection = try await server.accept()
                    let actual = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await sending.value
                    #expect(actual.head.uri == expectedTarget)
                }
            }
        }
    }

    @Test("Cancelling the task sending a request throws CancellationError, and the request is never answered")
    func cancellationThrowsCancellationError() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()

                    sending.cancel()

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    await #expect(throws: CancellationError.self) { try await awaitSending() }
                }
            }
        }
    }

    @Test("Any status, header field and body the server answers with reach the answer unchanged", .tags(.randomized))
    func answerCarriesAnyResponse() async throws {
        // Statuses AsyncHTTPClient hands over as they are: no 1xx, which is never a final answer,
        // no 3xx, which it may follow, and no 204, 205 or 304, which have no content.
        let statuses: [Int] = [200, 201, 202, 203, 206, 207, 400, 401, 402, 403, 404, 405, 407, 409, 410, 418, 422, 429, 451, 500, 501, 502, 503, 504, 599]
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let field = try #require(HTTPField.Name("X-Contract"))
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    await propertyCheck(count: 100, input: seeds) { seed in
                        var generator = Xoshiro256StarStar(seed: seed)
                        let expectedStatus = statuses[generator.integer(in: 0 ..< statuses.count)]
                        let expectedFieldValue = String((0 ..< generator.integer(in: 1 ... 16)).map { _ in letters[generator.integer(in: 0 ..< letters.count)] })
                        let expectedBody = Data((0 ..< generator.integer(in: 0 ... 64)).map { _ in UInt8(generator.integer(in: 0 ... 255)) })

                        let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                        let connection = try await server.accept()
                        _ = try await connection.receiveRequest()
                        try await connection.respond(status: HTTPResponseStatus(statusCode: expectedStatus), headers: ["X-Contract": expectedFieldValue, "Connection": "close"], body: expectedBody)
                        let actual = try await sending.value

                        #expect(actual.response.status.code == expectedStatus)
                        #expect(actual.response.headerFields[field] == expectedFieldValue)
                        #expect(actual.data == expectedBody)
                    }
                }
            }
        }
    }

    @Test("Any method with a body, header field and body the request carries reach the server unchanged", .tags(.randomized))
    func requestCarriesAnyContent() async throws {
        let methods: [HTTPRequest.Method] = [.post, .put, .patch, try #require(HTTPRequest.Method("PURGE"))]
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let field = try #require(HTTPField.Name("X-Contract"))
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    await propertyCheck(count: 100, input: seeds) { seed in
                        var generator = Xoshiro256StarStar(seed: seed)
                        let expectedMethod = methods[generator.integer(in: 0 ..< methods.count)]
                        let expectedFieldValue = String((0 ..< generator.integer(in: 1 ... 16)).map { _ in letters[generator.integer(in: 0 ..< letters.count)] })
                        let expectedBody = Data((0 ..< generator.integer(in: 0 ... 64)).map { _ in UInt8(generator.integer(in: 0 ... 255)) })

                        let sending = Task { try await sut.send(HTTPRequest(method: expectedMethod, url: url, headerFields: [field: expectedFieldValue]), body: expectedBody) }
                        let connection = try await server.accept()
                        let actual = try await connection.receiveRequest()
                        try await connection.respond(headers: ["Connection": "close"])
                        _ = try await sending.value

                        #expect(actual.head.method.rawValue == expectedMethod.rawValue)
                        #expect(actual.head.headers["X-Contract"] == [expectedFieldValue])
                        #expect(actual.body == expectedBody)
                    }
                }
            }
        }
    }
}
