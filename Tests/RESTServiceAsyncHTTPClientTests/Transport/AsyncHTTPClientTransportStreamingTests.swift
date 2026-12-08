// The streamed half of the transport contract (RESTServiceURLSessionTests'
// URLSessionTransportStreamingTests), run against the AsyncHTTPClient transport called directly,
// over an HTTPClient that reaches an HTTP1TestServer on a Unix domain socket. The server writes
// each part of the answer when the test says, so a test can hold the body's next part back, drop
// the connection partway, or see the connection close when the reader stops.

import Afluent
import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import NIOCore
import NIOHTTP1
import RESTServiceAsyncHTTPClient
import Testing

@Suite("AsyncHTTPClient transport: streamed bodies", .timeLimit(.minutes(1)))
struct AsyncHTTPClientTransportStreamingTests {
    @Test("The answer arrives with the head, and each part of the body reaches the reader before the server writes the next")
    func partArrivesBeforeTheNextIsWritten() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let field = try #require(HTTPField.Name("X-Contract"))
                    let expectedStatus: HTTPResponse.Status = .ok
                    let expectedFieldValue: String = "answered"
                    let expectedURL = url
                    let expectedFirst = Data("first,".utf8)
                    let expectedBody = Data("first,second".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let streaming = Task { try await sut.stream(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Transfer-Encoding": "chunked", "X-Contract": "answered"])))
                    let streamed = try await streaming.value
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "first,"))))
                    var chunks = streamed.body.makeAsyncIterator()
                    let actualFirst = try await chunks.next().map { Data($0) }
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "second"))))
                    try await connection.write(.end(nil))
                    var actualBody = actualFirst ?? Data()
                    while let chunk = try await chunks.next() {
                        actualBody.append(contentsOf: chunk)
                    }

                    #expect(streamed.response.status == expectedStatus)
                    #expect(streamed.response.headerFields[field] == expectedFieldValue)
                    #expect(streamed.url == expectedURL)
                    #expect(actualFirst == expectedFirst)
                    #expect(actualBody == expectedBody)
                }
            }
        }
    }

    @Test("An empty body arrives with no bytes, and its length is known to be zero")
    func emptyBodyHasNoBytes() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let expected = Data()
                    let expectedLength = HTTPBody.Length.known(0)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let streaming = Task { try await sut.stream(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond()
                    let streamed = try await streaming.value
                    var actual = Data()
                    for try await chunk in streamed.body {
                        actual.append(contentsOf: chunk)
                    }

                    #expect(actual == expected)
                    #expect(streamed.body.length == expectedLength)
                }
            }
        }
    }

    @Test("An error status is an answer like any other, with its body")
    func errorStatusIsAnswer() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let expectedStatus: HTTPResponse.Status = .notFound
                    let expectedBody = Data("problem".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let streaming = Task { try await sut.stream(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: .notFound, body: expectedBody)
                    let streamed = try await streaming.value
                    var actualBody = Data()
                    for try await chunk in streamed.body {
                        actualBody.append(contentsOf: chunk)
                    }

                    #expect(streamed.response.status == expectedStatus)
                    #expect(actualBody == expectedBody)
                }
            }
        }
    }

    @Test("A connection the server closes partway through the body throws connectionLost from reading it")
    func closedPartwayIsConnectionLost() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let expected = TransportFailure.connectionLost
                    let expectedFirst = Data("half".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let streaming = Task { try await sut.stream(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Length": "10"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "half"))))
                    let streamed = try await streaming.value
                    var chunks = streamed.body.makeAsyncIterator()
                    let actualFirst = try await chunks.next().map { Data($0) }

                    try await connection.close()

                    func readRest() async throws {
                        while try await chunks.next() != nil {}
                    }
                    await #expect(throws: expected) { try await readRest() }
                    #expect(actualFirst == expectedFirst)
                }
            }
        }
    }

    @Test("Cancelling the task reading the body closes the connection, and throws CancellationError")
    func cancellationClosesConnection() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let firstSeen = SingleValueSubject<Void>()
                    let reading = Task {
                        let streamed = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
                        for try await _ in streamed.body {
                            try? firstSeen.send()
                        }
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Transfer-Encoding": "chunked"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "first,"))))
                    try await firstSeen.execute()

                    reading.cancel()

                    func awaitReading() async throws {
                        try await reading.value
                    }
                    func receiveMore() async throws {
                        _ = try await connection.receive()
                    }
                    await #expect(throws: CancellationError.self) { try await awaitReading() }
                    await #expect(throws: HTTP1TestServer.Closed.self) { try await receiveMore() }
                }
            }
        }
    }

    @Test("Releasing the body before its end closes the connection")
    func releasingBodyClosesConnection() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let reading = Task {
                        let streamed = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
                        var chunks = streamed.body.makeAsyncIterator()
                        _ = try await chunks.next()
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Transfer-Encoding": "chunked"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "first,"))))

                    try await reading.value

                    func receiveMore() async throws {
                        _ = try await connection.receive()
                    }
                    await #expect(throws: HTTP1TestServer.Closed.self) { try await receiveMore() }
                }
            }
        }
    }

    @Test("A request body read in parts reaches the server whole, in chunks when its length is unknown")
    func requestBodyOfUnknownLengthIsChunked() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/uploads"))
                    let expectedBody = Data("first,second,third".utf8)
                    let expectedTransferEncoding: [String] = ["chunked"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let body = HTTPBody(AsyncStream { feed in
                        feed.yield(ArraySlice("first,".utf8))
                        feed.yield(ArraySlice("second,".utf8))
                        feed.yield(ArraySlice("third".utf8))
                        feed.finish()
                    }, length: .unknown)

                    let streaming = Task { try await sut.stream(HTTPRequest(method: .post, url: url), body: body) }
                    let connection = try await server.accept()
                    let (head, actualBody) = try await connection.receiveRequest()
                    try await connection.respond(status: .created)
                    _ = try await streaming.value

                    #expect(actualBody == expectedBody)
                    #expect(head.headers["Transfer-Encoding"] == expectedTransferEncoding)
                }
            }
        }
    }

    @Test("A request body of known length reaches the server whole, with that Content-Length")
    func requestBodyOfKnownLengthHasContentLength() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/uploads"))
                    let expectedBody = Data("first,second".utf8)
                    let expectedContentLength: [String] = ["12"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let body = HTTPBody(AsyncStream { feed in
                        feed.yield(ArraySlice("first,".utf8))
                        feed.yield(ArraySlice("second".utf8))
                        feed.finish()
                    }, length: .known(12))

                    let streaming = Task { try await sut.stream(HTTPRequest(method: .put, url: url), body: body) }
                    let connection = try await server.accept()
                    let (head, actualBody) = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await streaming.value

                    #expect(actualBody == expectedBody)
                    #expect(head.headers["Content-Length"] == expectedContentLength)
                }
            }
        }
    }

    @Test("An error the request body throws is thrown unchanged")
    func requestBodyErrorIsUnchanged() async throws {
        struct Unreadable: Error, Equatable {}
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/uploads"))
                    let expected = Unreadable()
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let body = HTTPBody(AsyncThrowingStream { feed in
                        feed.yield(ArraySlice("first,".utf8))
                        feed.finish(throwing: Unreadable())
                    }, length: .unknown)

                    let streaming = Task { try await sut.stream(HTTPRequest(method: .post, url: url), body: body) }

                    func awaitStreaming() async throws {
                        _ = try await streaming.value
                    }
                    await #expect(throws: expected) { try await awaitStreaming() }
                }
            }
        }
    }

    @Test("A 307 answering a streamed POST isn't followed, as it would send the body again, and is the answer")
    func temporaryRedirectIsTheAnswer() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(
                    eventLoopGroup: server.eventLoopGroup,
                    configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)
                ) { httpClient in
                    let url = try #require(server.url("/uploads"))
                    let other = try #require(server.url("/elsewhere"))
                    let expectedStatus: HTTPResponse.Status = .temporaryRedirect
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let body = HTTPBody(AsyncStream { feed in
                        feed.yield(ArraySlice("upload".utf8))
                        feed.finish()
                    }, length: .unknown)

                    let streaming = Task { try await sut.stream(HTTPRequest(method: .post, url: url), body: body) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: .temporaryRedirect, headers: ["Location": other.absoluteString])
                    let streamed = try await streaming.value

                    #expect(streamed.response.status == expectedStatus)
                }
            }
        }
    }
}
