import Afluent
import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import NIOCore
import NIOHTTP1
// AsyncHTTPClient has an HTTPClientError of its own, so RESTService's 4xx error is named through
// HTTPErrors, the module RESTService re-exports it from.
import RESTServiceAsyncHTTPClient
import Synchronization
import Testing

@Suite("RESTServiceAsyncHTTPClient: streamed requests through the production client", .timeLimit(.minutes(1)))
struct RESTServiceAsyncHTTPClientStreamingClientTests {
    @Test("A 4xx whose body arrives in parts throws HTTPClientError carrying the body, and the consumer never runs")
    func clientErrorCarriesStreamedBody() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let expected = HTTPErrors.HTTPClientError.notFound
                    let expectedData = Data(#"{"title":"Not Found"}"#.utf8)
                    let expectedConsumerRuns: Int = 0
                    let consumerRuns = Mutex(0)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let execution = Task {
                        try await sut.streamRequest(url) { _ in consumerRuns.withLock { $0 += 1 } }.execute()
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()

                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .notFound, headers: ["Transfer-Encoding": "chunked"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: #"{"title":"#))))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: #""Not Found"}"#))))
                    try await connection.write(.end(nil))

                    func awaitExecution() async throws {
                        try await execution.value
                    }
                    let actual = await #expect(throws: HTTPErrors.HTTPClientError.self) { try await awaitExecution() }
                    #expect(actual == expected)
                    #expect(actual?.data == expectedData)
                    #expect(consumerRuns.withLock { $0 } == expectedConsumerRuns)
                }
            }
        }
    }

    @Test("A connection the server closes partway through the body throws transportFailed(connectionLost)")
    func connectionLostPartway() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let expected = RESTServiceError.transportFailed(.connectionLost, request: HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService"]))
                    let firstSeen = SingleValueSubject<Void>()
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let execution = Task {
                        try await sut.streamRequest(url) { streamed in
                            for try await _ in streamed.body {
                                try? firstSeen.send()
                            }
                        }
                        .execute()
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Length": "10"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "half"))))
                    try await firstSeen.execute()

                    try await connection.close()

                    func awaitExecution() async throws {
                        try await execution.value
                    }
                    await #expect(throws: expected) { try await awaitExecution() }
                }
            }
        }
    }

    @Test("Cancelling the work partway through the body closes the connection, and throws CancellationError")
    func cancellingTheWorkStopsTheTransfer() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/export"))
                    let firstSeen = SingleValueSubject<Void>()
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let work = sut.streamRequest(url) { streamed in
                        for try await _ in streamed.body {
                            try? firstSeen.send()
                        }
                    }
                    let execution = Task { try await work.execute() }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Transfer-Encoding": "chunked"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "first,"))))
                    try await firstSeen.execute()

                    work.cancel()

                    func awaitExecution() async throws {
                        try await execution.value
                    }
                    func receiveMore() async throws {
                        _ = try await connection.receive()
                    }
                    await #expect(throws: CancellationError.self) { try await awaitExecution() }
                    await #expect(throws: HTTP1TestServer.Closed.self) { try await receiveMore() }
                }
            }
        }
    }
}
