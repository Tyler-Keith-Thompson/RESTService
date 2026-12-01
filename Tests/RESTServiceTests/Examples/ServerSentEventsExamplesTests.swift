// The examples of the "Receiving server-sent events" article, verbatim, so the article cannot
// drift from the code.

import Afluent
import AfluentTesting
import Clocks
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import Mockable
import RESTService
import Synchronization
import Testing
import URLMacro

// Receiving server-sent events, Overview: from here to the end of `prices(from:with:)`.
func prices(from url: URL, with client: any RESTService) async throws -> [String] {
    try await client.serverSentEvents(url) { events in
        var prices: [String] = []
        for try await event in events where event.type == "price" {
            prices.append(event.data)
        }
        return prices
    }
    .execute()
}

// Receiving server-sent events, Resuming a dropped stream: from here to the end of
// `follow(_:with:clock:onEvent:)`.
/// Where a stream left off: the event to resume after, and how long to wait first.
struct Resumption: Sendable {
    var lastEventID: LastEventID?
    var reconnectionTime: Duration
}

func follow(
    _ url: URL,
    with client: any RESTService,
    clock: some Clock<Duration>,
    onEvent: @escaping @Sendable (Event) async -> Void
) async throws {
    var resumption = Resumption(lastEventID: nil, reconnectionTime: .seconds(3))
    while true {
        let previous = resumption
        resumption = try await client.serverSentEvents(url, lastEventID: previous.lastEventID) { events in
            var iterator = events.makeAsyncIterator()
            do {
                while let event = try await iterator.next() {
                    await onEvent(event)
                }
            } catch let error as RESTServiceError {
                guard case .transportFailed = error else { throw error }
            }
            let id = iterator.lastEventID
            return Resumption(
                lastEventID: try id.isEmpty ? nil : LastEventID(id),
                reconnectionTime: iterator.reconnectionTime ?? previous.reconnectionTime
            )
        }
        .execute()
        try await clock.sleep(for: resumption.reconnectionTime)
    }
}

@Suite("Article examples: receiving server-sent events", .timeLimit(.minutes(1)))
struct ServerSentEventsExamplesTests {
    @Test("Overview: the price events' data is collected, other events skipped, until the stream ends")
    func pricesCollected() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/prices")
            let expected = ["101.5", "102"]
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willReturn(RESTServiceStreamedResponse(
                    response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]),
                    body: HTTPBody("event: price\ndata: 101.5\n\n: keep-alive\n\nevent: news\ndata: open\n\nevent: price\ndata: 102\n\n"),
                    url: url
                ))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let client = Container.RESTService(RESTServiceConfiguration(transport: transport))

            let actual = try await prices(from: url, with: client)

            #expect(actual == expected)
        }
    }

    @Test("Resuming a dropped stream: after the connection drops, the next request waits the server's retry and resumes after the last event, until a 204 stops it")
    func followResumes() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/feed")
            let lastEventIDName = try #require(HTTPField.Name("Last-Event-ID"))
            let expectedEvents = [Event(data: "a", id: "1", retry: .milliseconds(250)), Event(data: "b", id: "1")]
            let expectedSentIDs: [String?] = [nil, "1", "1"]
            let expectedError = NotEventStream()
            let sentIDs = Mutex<[String?]>([])
            let received = Mutex<[Event]>([])
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { request, _ in
                    let attempt = sentIDs.withLock { sentIDs in
                        sentIDs.append(request.headerFields[lastEventIDName])
                        return sentIDs.count
                    }
                    switch attempt {
                    case 1:
                        // A block finished, then one cut off by the dropped connection.
                        return RESTServiceStreamedResponse(
                            response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]),
                            body: HTTPBody(AsyncThrowingStream { feed in
                                feed.yield(ArraySlice("retry: 250\nid: 1\ndata: a\n\nid: 2\ndata: cut".utf8))
                                feed.finish(throwing: TransportFailure.connectionLost)
                            }, length: .unknown),
                            url: url
                        )
                    case 2:
                        // Resumed: the stream ends without setting an ID of its own.
                        return RESTServiceStreamedResponse(
                            response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]),
                            body: HTTPBody("data: b\n\n"),
                            url: url
                        )
                    default:
                        return RESTServiceStreamedResponse(response: HTTPResponse(status: .noContent), body: HTTPBody(), url: url)
                    }
                }
            let clock = TestClock()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let client = Container.RESTService(RESTServiceConfiguration(transport: transport))
            let following = Task {
                try await follow(url, with: client, clock: clock) { event in
                    received.withLock { $0.append(event) }
                }
            }

            // Each wait has begun once the clock holds a sleep; checkSuspension throws while it does.
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))
            await clock.advance(by: .milliseconds(250))
            try await wait(until: await (try? clock.checkSuspension()) == nil, timeout: .seconds(30))
            await clock.advance(by: .milliseconds(250))

            func awaitFollowing() async throws {
                try await following.value
            }
            await #expect(throws: expectedError) { try await awaitFollowing() }
            #expect(received.withLock { $0 } == expectedEvents)
            #expect(sentIDs.withLock { $0 } == expectedSentIDs)
        }
    }

    @Test("Resuming a dropped stream: an ID HTTP can't carry stops the loop with MalformedLastEventID rather than resuming from the start")
    func followStopsOnUnsendableID() async {
        await withTestContainer {
            let url = #URL("https://api.example.com/feed")
            let expectedError = MalformedLastEventID()
            let expectedRequests: Int = 1
            let requests = Mutex(0)
            let transport = MockRESTServiceTransport()
            given(transport)
                .stream(.any, body: .any)
                .willProduce { _, _ in
                    requests.withLock { $0 += 1 }
                    // The id field's value, less its one leading space, is " 7".
                    return RESTServiceStreamedResponse(
                        response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]),
                        body: HTTPBody("id:  7\ndata: a\n\n"),
                        url: url
                    )
                }
            let clock = TestClock()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let client = Container.RESTService(RESTServiceConfiguration(transport: transport))

            func following() async throws {
                try await follow(url, with: client, clock: clock) { _ in }
            }

            await #expect(throws: expectedError) { try await following() }
            #expect(requests.withLock { $0 } == expectedRequests)
        }
    }
}
