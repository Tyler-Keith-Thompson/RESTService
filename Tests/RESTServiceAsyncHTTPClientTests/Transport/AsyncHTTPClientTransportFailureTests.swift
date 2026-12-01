// Each TransportFailure category, produced for real by AsyncHTTPClient against an HTTP1TestServer
// that misbehaves on cue: a socket nobody listens on, a client already shut down, a connection
// dropped or reset at each point of the exchange, a server that never answers, a redirect cycle
// and a response that can't be parsed. The timeouts are the client's own, kept short; nothing
// else waits on the clock.

import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import NIOCore
import NIOHTTP1
import RESTServiceAsyncHTTPClient
import Testing

@Suite("AsyncHTTPClient transport: failures", .timeLimit(.minutes(1)))
struct AsyncHTTPClientTransportFailureTests {
    @Test("A socket file that doesn't exist throws notSent")
    func missingSocketIsNotSent() async throws {
        var configuration = HTTPClient.Configuration()
        configuration.connectionPool.retryConnectionEstablishment = false
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: configuration) { httpClient in
                    let url = try #require(URL(httpURLWithSocketPath: "\(server.socketPath).missing", uri: "/users"))
                    let expected = TransportFailure.notSent
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)

                    func send() async throws {
                        _ = try await sut.send(HTTPRequest(method: .post, url: url), body: Data("once".utf8))
                    }

                    await #expect(throws: expected) { try await send() }
                }
            }
        }
    }

    @Test("A socket file that doesn't exist throws notSent once the client stops retrying at its connect timeout")
    func missingSocketAfterRetriesIsNotSent() async throws {
        var configuration = HTTPClient.Configuration()
        configuration.timeout = HTTPClient.Configuration.Timeout(connect: .milliseconds(100))
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: configuration) { httpClient in
                    let url = try #require(URL(httpURLWithSocketPath: "\(server.socketPath).missing", uri: "/users"))
                    let expected = TransportFailure.notSent
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)

                    func send() async throws {
                        _ = try await sut.send(HTTPRequest(method: .post, url: url), body: Data("once".utf8))
                    }

                    await #expect(throws: expected) { try await send() }
                }
            }
        }
    }

    @Test("A client already shut down throws notSent")
    func shutDownClientIsNotSent() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                let httpClient = HTTPClient(eventLoopGroup: server.eventLoopGroup)
                try await httpClient.shutdown()
                let url = try #require(server.url("/users"))
                let expected = TransportFailure.notSent
                Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)

                func send() async throws {
                    _ = try await sut.send(HTTPRequest(method: .post, url: url), body: Data("once".utf8))
                }

                await #expect(throws: expected) { try await send() }
            }
        }
    }

    // The client may have written the whole request before it learns of the close, so whether it
    // arrived is unknown, and it isn't notSent. The server waits for the head, so the request is on
    // this connection and not queued for another, and closes with the body unread, which on Linux
    // answers with a reset rather than an end of stream.
    @Test("A connection the server closes before reading the request's body throws connectionLost")
    func closedBeforeReadingIsConnectionLost() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected = TransportFailure.connectionLost
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)
                    let sending = Task { try await sut.send(HTTPRequest(method: .post, url: url), body: Data("once".utf8)) }
                    let connection = try await server.accept()
                    _ = try await connection.receive()

                    try await connection.close()

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    await #expect(throws: expected) { try await awaitSending() }
                }
            }
        }
    }

    @Test("A connection the server closes after reading the request, before answering, throws connectionLost")
    func closedBeforeAnsweringIsConnectionLost() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected = TransportFailure.connectionLost
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)
                    let sending = Task { try await sut.send(HTTPRequest(method: .post, url: url), body: Data("once".utf8)) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()

                    try await connection.close()

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    await #expect(throws: expected) { try await awaitSending() }
                }
            }
        }
    }

    @Test("A connection the server closes partway through the response's body throws connectionLost")
    func closedMidResponseIsConnectionLost() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected = TransportFailure.connectionLost
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)
                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Length": "10"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "half"))))

                    try await connection.close()

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    await #expect(throws: expected) { try await awaitSending() }
                }
            }
        }
    }

    @Test("A server that reads the request and never answers throws timedOut at the client's read timeout")
    func unansweredIsTimedOut() async throws {
        var configuration = HTTPClient.Configuration()
        configuration.timeout = HTTPClient.Configuration.Timeout(read: .milliseconds(100))
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: configuration) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected = TransportFailure.timedOut
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)
                    let sending = Task { try await sut.send(HTTPRequest(method: .post, url: url), body: Data("once".utf8)) }
                    let connection = try await server.accept()

                    _ = try await connection.receiveRequest()

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    await #expect(throws: expected) { try await awaitSending() }
                }
            }
        }
    }

    @Test("A redirect back to the URL that answered, which the client refuses as a cycle, throws other")
    func redirectCycleIsOther() async throws {
        var configuration = HTTPClient.Configuration()
        configuration.redirectConfiguration = .follow(max: 5, allowCycles: false)
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: configuration) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected = TransportFailure.other
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)
                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()

                    try await connection.respond(status: .found, headers: ["Location": "/users"])

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    await #expect(throws: expected) { try await awaitSending() }
                }
            }
        }
    }

    @Test("A response the client can't parse throws other")
    func malformedResponseIsOther() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected = TransportFailure.other
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)
                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()

                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Length": "not a number"])))

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    await #expect(throws: expected) { try await awaitSending() }
                }
            }
        }
    }

    @Test("A request whose task is cancelled before it is sent throws CancellationError, not the connection's failure")
    func cancelledBeforeSendingIsCancellation() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { httpClient in
                    let url = try #require(URL(httpURLWithSocketPath: "\(server.socketPath).missing", uri: "/users"))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)
                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }

                    sending.cancel()

                    func awaitSending() async throws {
                        _ = try await sending.value
                    }
                    await #expect(throws: CancellationError.self) { try await awaitSending() }
                }
            }
        }
    }
}
