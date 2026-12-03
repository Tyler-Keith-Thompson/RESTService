// The client's serverSentEvents over a mocked transport: the request asks for an event stream
// with Accept, Cache-Control and, when given, Last-Event-ID, before the caller's modifier runs; a
// response that isn't an event stream throws NotEventStream before the consumer runs; events reach
// the consumer as their chunks arrive; a stream that fails partway leaves the iterator holding
// what a caller needs to reconnect; cancelling ends the consumer's loop with CancellationError; an
// error the consumer throws arrives unchanged; and nothing is sent until the work is executed. The
// transports' own suites run it over a stubbed session and a real socket.

import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTService
import Synchronization
import Testing
import URLMacro

@Suite("RESTService: server-sent events", .timeLimit(.minutes(1)))
struct RESTServiceServerSentEventsTests {
    @Test("The request asks for an event stream, replacing the configuration's Accept, carries Last-Event-ID when given, and the modifier sees and may change it")
    func requestAsksForEventStream() async throws {
        try await withTestContainer {
            let url = #URL("events")
            let lastEventIDName = try #require(HTTPField.Name("Last-Event-ID"))
            let traceName = try #require(HTTPField.Name("X-Trace"))
            let expectedSeen: HTTPFields = [.accept: "text/event-stream", .userAgent: "RESTService", .cacheControl: "no-cache", lastEventIDName: "41"]
            let expectedRequest = HTTPRequest(
                method: .get,
                scheme: "https",
                authority: "api.example.com",
                path: "/v1/events",
                headerFields: [.accept: "text/event-stream", .userAgent: "RESTService", .cacheControl: "no-cache", lastEventIDName: "41", traceName: "abc"]
            )
            let seen = Mutex<HTTPFields?>(nil)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: HTTPBody(), url: #URL("https://api.example.com/v1/events")))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let configuration = RESTServiceConfiguration(baseURL: #URL("https://api.example.com/v1/"), headerFields: [.accept: "application/json"], transport: transport)
            let sut = Container.RESTService(configuration)

            try await sut.serverSentEvents(url, lastEventID: try LastEventID("41"), requestModifier: {
                var request = $0
                seen.withLock { $0 = request.headerFields }
                request.headerFields[traceName] = "abc"
                return request
            }) { events in
                for try await _ in events {}
            }
            .execute()

            #expect(seen.withLock { $0 } == expectedSeen)
            verify(transport).stream(.value(expectedRequest), body: .any).called(.once)
        }
    }

    @Test("Without a last event ID, no Last-Event-ID field is sent, and the modifier may replace Accept")
    func noLastEventID() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/events")
            let expectedRequest = HTTPRequest(method: .post, url: url, headerFields: [.userAgent: "RESTService", .accept: "text/event-stream, */*", .cacheControl: "no-cache"])
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: HTTPBody(), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            try await sut.serverSentEvents(url, method: .post, body: HTTPBody("{}"), requestModifier: {
                var request = $0
                request.headerFields[.accept] = "text/event-stream, */*"
                return request
            }) { _ in () }
            .execute()

            verify(transport).stream(.value(expectedRequest), body: .any).called(.once)
        }
    }

    @Test("A 200 that isn't text/event-stream throws NotEventStream, and the consumer never runs")
    func notEventStreamThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/events")
            let expected = NotEventStream()
            let expectedConsumerRuns: Int = 0
            let consumerRuns = Mutex(0)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), body: HTTPBody("{}"), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                try await sut.serverSentEvents(url) { _ in consumerRuns.withLock { $0 += 1 } }.execute()
            }

            await #expect(throws: expected) { try await execute() }
            #expect(consumerRuns.withLock { $0 } == expectedConsumerRuns)
        }
    }

    @Test("A 204 throws NotEventStream, as WHATWG HTML §9.2.2 fails the connection for any status but 200")
    func noContentThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/events")
            let expected = NotEventStream()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .noContent, headerFields: [.contentType: "text/event-stream"]), body: HTTPBody(), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                try await sut.serverSentEvents(url) { _ in () }.execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }

    @Test("A 4xx throws HTTPClientError, as every streamed request does, before the consumer runs")
    func clientErrorThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/events")
            let expected = HTTPClientError.unauthorized
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .unauthorized), body: HTTPBody(), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                try await sut.serverSentEvents(url) { _ in () }.execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }

    @Test("Each event reaches the consumer as soon as its chunk arrives, and the work gives what the consumer returns")
    func eventsArriveAsTheirChunksDo() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/events")
            let expectedFirst = Event(type: "greeting", data: "hello", id: "1")
            let expected = [Event(type: "greeting", data: "hello", id: "1"), Event(data: "world", id: "1")]
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let firstSeen = SingleValueSubject<Event>()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: HTTPBody(chunks, length: .unknown), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let execution = Task {
                try await sut.serverSentEvents(url) { events in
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

            feed.yield(ArraySlice("event: greeting\nid: 1\ndata: hello\n\ndata: wor".utf8))
            let actualFirst = try await firstSeen.execute()
            feed.yield(ArraySlice("ld\n\n".utf8))
            feed.finish()
            let actual = try await execution.value

            #expect(actualFirst == expectedFirst)
            #expect(actual == expected)
        }
    }

    @Test("A connection lost partway throws transportFailed(connectionLost), and the iterator keeps the last event ID and reconnection time to resume with")
    func connectionLostKeepsResumeState() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/events")
            let expectedError = RESTServiceError.transportFailed(.connectionLost, request: HTTPRequest(method: .get, url: url, headerFields: [.userAgent: "RESTService", .accept: "text/event-stream", .cacheControl: "no-cache"]))
            let expectedLastEventID = try LastEventID("5")
            let expectedReconnectionTime: Duration? = .seconds(3)
            let resume = Mutex<(LastEventID?, Duration?)>((nil, nil))
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]),
                    body: HTTPBody(AsyncThrowingStream { feed in
                        feed.yield(ArraySlice("retry: 3000\n\nid: 5\ndata: a\n\nid: 6\ndata: cut".utf8))
                        feed.finish(throwing: TransportFailure.connectionLost)
                    }, length: .unknown),
                    url: url
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                try await sut.serverSentEvents(url) { events in
                    var iterator = events.makeAsyncIterator()
                    defer { resume.withLock { $0 = (try? LastEventID(iterator.lastEventID), iterator.reconnectionTime) } }
                    while try await iterator.next() != nil {}
                }
                .execute()
            }

            await #expect(throws: expectedError) { try await execute() }
            #expect(resume.withLock { $0.0 } == expectedLastEventID)
            #expect(resume.withLock { $0.1 } == expectedReconnectionTime)
        }
    }

    @Test("Cancelling the work partway through the stream ends the consumer's loop with CancellationError, though the stubbed body ends with nil")
    func cancellingStopsTheStream() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/events")
            let expectedLoopThrewCancellation = true
            let (chunks, feed) = AsyncThrowingStream.makeStream(of: ArraySlice<UInt8>.self)
            let firstSeen = SingleValueSubject<Void>()
            let loopThrewCancellation = Mutex(false)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: HTTPBody(chunks, length: .unknown), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let work = sut.serverSentEvents(url) { events in
                do {
                    for try await _ in events {
                        try? firstSeen.send()
                    }
                } catch {
                    loopThrewCancellation.withLock { $0 = error is CancellationError }
                    throw error
                }
            }
            let execution = Task { try await work.execute() }
            feed.yield(ArraySlice("data: a\n\n".utf8))
            try await firstSeen.execute()

            work.cancel()

            func awaitExecution() async throws {
                try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            #expect(loopThrewCancellation.withLock { $0 } == expectedLoopThrewCancellation)
        }
    }

    @Test("An error the consumer throws reaches the caller unchanged")
    func consumerErrorReachesCaller() async throws {
        struct ConsumerFailed: Error, Equatable {}
        await withTestContainer {
            let url = #URL("https://example.com/events")
            let expected = ConsumerFailed()
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: HTTPBody("data: a\n\n"), url: url))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func execute() async throws {
                try await sut.serverSentEvents(url) { events in
                    for try await _ in events {
                        throw ConsumerFailed()
                    }
                }
                .execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }

    @Test("Building the work without executing it sends no request")
    func buildingSendsNothing() {
        withTestContainer {
            let url = #URL("https://example.com/events")
            let transport = MockRESTServiceTransport()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(transport: transport))

            _ = sut.serverSentEvents(url) { _ in () }

            verify(transport).stream(.any, body: .any).called(.never)
        }
    }
}
