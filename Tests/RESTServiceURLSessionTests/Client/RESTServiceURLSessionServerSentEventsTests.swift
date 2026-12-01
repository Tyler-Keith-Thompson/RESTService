// Server-sent events through the production client over a stubbed session: the request the
// session receives asks for an event stream, a body split anywhere (a CR ending one piece and its
// LF starting the next) reads as its events, and a response of another media type throws
// NotEventStream.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTServiceURLSession: server-sent events through the production client", .timeLimit(.minutes(1)))
struct RESTServiceURLSessionServerSentEventsTests {
    @Test("The session receives a request for an event stream, and the pieces it delivers read as their events")
    func eventsThroughTheSession() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/events")
            let lastEventIDName = try #require(HTTPField.Name("Last-Event-ID"))
            let expectedEvents = [Event(data: "a\nb", id: "1", retry: .milliseconds(100)), Event(type: "done", data: "c", id: "1")]
            let expectedLastEventID = "1"
            let expectedAccept = "text/event-stream"
            let expectedCacheControl = "no-cache"
            let expectedSentLastEventID = "0"
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "text/event-stream"]), inChunks: [
                    StubbedChunk(Data("retry: 100\nid: 1\ndata: a\r".utf8)),
                    StubbedChunk(Data("\ndata: b\r\n\r\nevent: done\n".utf8)),
                    StubbedChunk(Data("data: c\n\n".utf8)),
                ])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let actual = try await sut.serverSentEvents(url, lastEventID: try LastEventID("0")) { events in
                var iterator = events.makeAsyncIterator()
                var received: [Event] = []
                while let event = try await iterator.next() {
                    received.append(event)
                }
                return (received, iterator.lastEventID)
            }
            .execute()

            let sent = try #require(session.receivedRequests.first)
            #expect(actual.0 == expectedEvents)
            #expect(actual.1 == expectedLastEventID)
            #expect(sent.headerFields[.accept] == expectedAccept)
            #expect(sent.headerFields[.cacheControl] == expectedCacheControl)
            #expect(sent.headerFields[lastEventIDName] == expectedSentLastEventID)
        }
    }

    @Test("A response that isn't text/event-stream throws NotEventStream")
    func otherMediaTypeThrows() async throws {
        await withTestContainer {
            let url = #URL("https://example.com/events")
            let expected = NotEventStream()
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "text/html"]), inChunks: [StubbedChunk(Data("<html>".utf8))])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func execute() async throws {
                try await sut.serverSentEvents(url) { events in
                    for try await _ in events {}
                }
                .execute()
            }

            await #expect(throws: expected) { try await execute() }
        }
    }

    @Test("On Apple platforms an event reaches the consumer before the next piece is delivered; on Linux, once the body has arrived")
    func eventArrivesBeforeTheNextPiece() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/events")
            let expected = [Event(data: "first"), Event(data: "second")]
            let secondGate = ResponseGate()
            let session = URLSession.stubbed(
                NetworkStub(url, respond: StubbedResponse(headerFields: [.contentType: "text/event-stream"]), inChunks: [
                    StubbedChunk(Data("data: first\n\n".utf8)),
                    StubbedChunk(Data("data: second\n\n".utf8), heldBy: secondGate),
                ])
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let firstSeen = SingleValueSubject<Void>()
            let execution = Task {
                try await sut.serverSentEvents(url) { events in
                    var received: [Event] = []
                    for try await event in events {
                        received.append(event)
                        try? firstSeen.send()
                    }
                    return received
                }
                .execute()
            }
            try await secondGate.requestReceived()
            // On Linux the transport collects the body before the consumer runs, so the first
            // event can't arrive before the second piece is released.
            #if canImport(Darwin)
            try await firstSeen.execute()
            #endif

            secondGate.open()
            let actual = try await execution.value

            #expect(actual == expected)
        }
    }
}
