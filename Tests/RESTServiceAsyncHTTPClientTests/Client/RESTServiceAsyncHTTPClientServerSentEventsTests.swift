// Server-sent events through the production client over a real socket: the server receives a
// request for an event stream, each event reaches the consumer before the server writes the next
// piece, a piece split anywhere (a CR ending one write and its LF starting the next) reads whole,
// a connection the server closes partway throws with the iterator holding what a caller needs to
// resume, and cancelling the work closes the connection.

import Afluent
import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import NIOCore
import NIOHTTP1
import RESTServiceAsyncHTTPClient
import Synchronization
import Testing

@Suite("RESTServiceAsyncHTTPClient: server-sent events through the production client", .timeLimit(.minutes(1)))
struct RESTServiceAsyncHTTPClientServerSentEventsTests {
    @Test("The server receives a request for an event stream, and each event reaches the consumer before the next piece is written")
    func eventsArriveAsWritten() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/events"))
                    let expectedAccept = ["text/event-stream"]
                    let expectedCacheControl = ["no-cache"]
                    let expectedLastEventID = ["seven"]
                    let expectedFirst = Event(type: "tick", data: "1", id: "8")
                    let expected = [Event(type: "tick", data: "1", id: "8"), Event(data: "2\n3", id: "8")]
                    let firstSeen = SingleValueSubject<Event>()
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let execution = Task {
                        try await sut.serverSentEvents(url, lastEventID: try LastEventID("seven")) { events in
                            var received: [Event] = []
                            for try await event in events {
                                if received.isEmpty {
                                    try? firstSeen.send(event)
                                }
                                received.append(event)
                            }
                            return received
                        }
                        .execute()
                    }
                    let connection = try await server.accept()
                    let (head, _) = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Type": "text/event-stream", "Transfer-Encoding": "chunked"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "event: tick\nid: 8\ndata: 1\n\n"))))

                    let actualFirst = try await firstSeen.execute()
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "data: 2\r"))))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "\ndata: 3\n\n"))))
                    try await connection.write(.end(nil))
                    let actual = try await execution.value

                    #expect(head.headers["Accept"] == expectedAccept)
                    #expect(head.headers["Cache-Control"] == expectedCacheControl)
                    #expect(head.headers["Last-Event-ID"] == expectedLastEventID)
                    #expect(actualFirst == expectedFirst)
                    #expect(actual == expected)
                }
            }
        }
    }

    @Test("A connection the server closes partway throws transportFailed(connectionLost), and the iterator keeps the last event ID and reconnection time")
    func connectionLostKeepsResumeState() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/events"))
                    let expectedError = RESTServiceError.transportFailed(.connectionLost, request: HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService", .accept: "text/event-stream", .cacheControl: "no-cache"]))
                    let expectedLastEventID = "2"
                    let expectedReconnectionTime: Duration? = .milliseconds(1500)
                    let resume = Mutex<(String, Duration?)>(("", nil))
                    let firstSeen = SingleValueSubject<Void>()
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let execution = Task {
                        try await sut.serverSentEvents(url) { events in
                            var iterator = events.makeAsyncIterator()
                            defer { resume.withLock { $0 = (iterator.lastEventID, iterator.reconnectionTime) } }
                            while try await iterator.next() != nil {
                                try? firstSeen.send()
                            }
                        }
                        .execute()
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Type": "text/event-stream", "Transfer-Encoding": "chunked"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "retry: 1500\nid: 2\ndata: a\n\nid: 3\ndata: cut"))))
                    try await firstSeen.execute()

                    try await connection.close()

                    func awaitExecution() async throws {
                        try await execution.value
                    }
                    await #expect(throws: expectedError) { try await awaitExecution() }
                    #expect(resume.withLock { $0.0 } == expectedLastEventID)
                    #expect(resume.withLock { $0.1 } == expectedReconnectionTime)
                }
            }
        }
    }

    @Test("Cancelling the work partway through the stream closes the connection, and throws CancellationError")
    func cancellingClosesTheConnection() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/events"))
                    let firstSeen = SingleValueSubject<Void>()
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))
                    let work = sut.serverSentEvents(url) { events in
                        for try await _ in events {
                            try? firstSeen.send()
                        }
                    }
                    let execution = Task { try await work.execute() }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.write(.head(HTTPResponseHead(version: .http1_1, status: .ok, headers: ["Content-Type": "text/event-stream", "Transfer-Encoding": "chunked"])))
                    try await connection.write(.body(.byteBuffer(ByteBuffer(string: "data: a\n\n"))))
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
