// The test server's own tests, through a plain AsyncHTTPClient client with no transport in front,
// so a failure here is the fixture's, not the code under test's.

import AsyncHTTPClient
import Foundation
import NIOCore
import NIOHTTP1
import Testing

@Suite("HTTP1TestServer: a gated HTTP/1.1 server on a Unix domain socket", .timeLimit(.minutes(1)))
struct HTTP1TestServerTests {
    @Test("The socket path fits sun_path on every platform and lies under /tmp")
    func socketPathIsShort() async throws {
        let expectedPrefix: String = "/tmp/"
        let darwinLimit: Int = 104

        let actual = try await HTTP1TestServer.withServer { server in server.socketPath }

        #expect(actual.hasPrefix(expectedPrefix))
        #expect(actual.utf8.count < darwinLimit)
    }

    @Test("The socket's directory is gone once the server stops")
    func directoryRemovedAfterwards() async throws {
        let socketPath = try await HTTP1TestServer.withServer { server in server.socketPath }

        let actual = FileManager.default.fileExists(atPath: (socketPath as NSString).deletingLastPathComponent)

        #expect(actual == false)
    }

    @Test("A request arrives as its head, with the target's path and query, then its body and end, and the response the test writes reaches the client")
    func requestArrivesAndResponseReturns() async throws {
        let expectedMethod: HTTPMethod = .POST
        let expectedTarget: String = "/users?page=2"
        let expectedRequestBody = Data("ping".utf8)
        let expectedStatus: HTTPResponseStatus = .accepted
        let expectedResponseBody = Data("pong".utf8)
        try await HTTP1TestServer.withServer { server in
            try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { client in
                var request = HTTPClientRequest(url: try #require(server.url("/users?page=2")).absoluteString)
                request.method = .POST
                request.body = .bytes(ByteBuffer(bytes: expectedRequestBody))
                async let response = client.execute(request, timeout: .seconds(30))
                let connection = try await server.accept()

                let actual = try await connection.receiveRequest()
                try await connection.respond(status: .accepted, body: expectedResponseBody)

                #expect(actual.head.method == expectedMethod)
                #expect(actual.head.uri == expectedTarget)
                #expect(actual.body == expectedRequestBody)
                let answer = try await response
                let answerBody = try await answer.body.collect(upTo: .max)
                #expect(answer.status == expectedStatus)
                #expect(Data(answerBody.readableBytesView) == expectedResponseBody)
            }
        }
    }

    @Test("Nothing reaches the client until the test writes the response's end")
    func responseIsGated() async throws {
        let expected = Data("partial".utf8)
        try await HTTP1TestServer.withServer { server in
            try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { client in
                let request = HTTPClientRequest(url: try #require(server.url("/")).absoluteString)
                async let response = client.execute(request, timeout: .seconds(30))
                let connection = try await server.accept()
                _ = try await connection.receiveRequest()
                try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Length": "7"])))
                let answer = try await response
                var body = answer.body.makeAsyncIterator()

                try await connection.write(.body(.byteBuffer(ByteBuffer(bytes: expected))))
                let actual = try await body.next()

                #expect(actual.map { Data($0.readableBytesView) } == expected)
                try await connection.write(.end(nil))
                let rest = try await body.next()
                #expect(rest == nil)
            }
        }
    }

    @Test("Unencoded bytes reach the client exactly as written: the status, each field and the body")
    func unencodedBytesReachTheClient() async throws {
        let expectedStatus: UInt = 299
        let expectedField: [String] = ["as written"]
        let expectedBody = Data("raw".utf8)
        let response = Data("HTTP/1.1 299 As Written\r\nX-Raw: as written\r\nContent-Length: 3\r\n\r\nraw".utf8)
        try await HTTP1TestServer.withServer { server in
            try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { client in
                let request = HTTPClientRequest(url: try #require(server.url("/")).absoluteString)
                async let answer = client.execute(request, timeout: .seconds(30))
                let connection = try await server.accept()
                _ = try await connection.receiveRequest()

                try await connection.writeUnencoded(response)

                let actual = try await answer
                let actualBody = try await actual.body.collect(upTo: .max)
                #expect(actual.status.code == expectedStatus)
                #expect(actual.headers["X-Raw"] == expectedField)
                #expect(Data(actualBody.readableBytesView) == expectedBody)
            }
        }
    }

    @Test("Unencoded bytes skip NIO's header validation: a field value holding NUL, which that validation refuses, reaches the client, whose parser refuses it")
    func unencodedBytesSkipValidation() async throws {
        let response = Data("HTTP/1.1 200 OK\r\nX-Raw: a\u{0}b\r\nContent-Length: 0\r\n\r\n".utf8)
        try await HTTP1TestServer.withServer { server in
            try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { client in
                let request = HTTPClientRequest(url: try #require(server.url("/")).absoluteString)
                let answer = Task { try await client.execute(request, timeout: .seconds(30)) }
                let connection = try await server.accept()
                _ = try await connection.receiveRequest()

                try await connection.writeUnencoded(response)

                func awaitAnswer() async throws {
                    _ = try await answer.value
                }
                await #expect(throws: HTTPParserError.self) { try await awaitAnswer() }
            }
        }
    }

    @Test("Closing the connection ends the client's request with an error, and the test's next receive with Closed")
    func closeEndsTheRequest() async throws {
        try await HTTP1TestServer.withServer { server in
            try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { client in
                let request = HTTPClientRequest(url: try #require(server.url("/")).absoluteString)
                let response = Task { try await client.execute(request, timeout: .seconds(30)) }
                let connection = try await server.accept()
                _ = try await connection.receiveRequest()

                try await connection.close()

                func awaitResponse() async throws {
                    _ = try await response.value
                }
                await #expect(throws: (any Error).self) { try await awaitResponse() }
                await #expect(throws: HTTP1TestServer.Closed()) { _ = try await connection.receive() }
            }
        }
    }
}
