// Hand-worked cases of the text/event-stream format, WHATWG HTML §9.2.5 and §9.2.6, read from a
// response's body in the chunks given: the spec's own example streams, each field's rule, each
// line ending, byte order marks, UTF-8 split between chunks, and the end of the body. Each case
// checks the events, then the last event ID and reconnection time the iterator holds at the end.

import Foundation
import HTTPTypes
import RESTService
import Testing
import URLMacro

/// One stream: its chunks, and the events, last event ID and reconnection time it reads as.
struct EventStreamCase: Sendable, CustomTestStringConvertible {
    let rule: String
    let chunks: [[UInt8]]
    let events: [Event]
    var lastEventID = ""
    var reconnectionTime: Duration?

    var testDescription: String { rule }
}

@Suite("ServerSentEventSequence: reading an event stream", .timeLimit(.minutes(1)))
struct ServerSentEventSequenceTests {
    static let cases: [EventStreamCase] = [
        EventStreamCase(
            rule: "The spec's YHOO example: data lines join with a line feed, and the event's type is message",
            chunks: [Array("data: YHOO\ndata: +2\ndata: 10\n\n".utf8)],
            events: [Event(data: "YHOO\n+2\n10")]
        ),
        EventStreamCase(
            rule: "The spec's four blocks: a comment dispatches nothing, an id sets the last event ID, an id with no value resets it, and one leading space is stripped",
            chunks: [Array(": test stream\n\ndata: first event\nid: 1\n\ndata:second event\nid\n\ndata:  third event\n\n".utf8)],
            events: [Event(data: "first event", id: "1"), Event(data: "second event"), Event(data: " third event")]
        ),
        EventStreamCase(
            rule: "The spec's data blocks: a data field with no colon appends an empty line, and the block the end cuts off is discarded",
            chunks: [Array("data\n\ndata\ndata\n\ndata:".utf8)],
            events: [Event(data: ""), Event(data: "\n")]
        ),
        EventStreamCase(
            rule: "The spec's data:test and data: test are the same event",
            chunks: [Array("data:test\n\ndata: test\n\n".utf8)],
            events: [Event(data: "test"), Event(data: "test")]
        ),
        EventStreamCase(
            rule: "An event field sets the type of its event alone",
            chunks: [Array("event: add\ndata: 1\n\ndata: 2\n\n".utf8)],
            events: [Event(type: "add", data: "1"), Event(data: "2")]
        ),
        EventStreamCase(
            rule: "An event field with an empty value leaves the type message, and the last event field of a block wins",
            chunks: [Array("event\ndata: x\n\nevent: a\nevent: b\ndata: y\n\n".utf8)],
            events: [Event(data: "x"), Event(type: "b", data: "y")]
        ),
        EventStreamCase(
            rule: "An id persists to later events that have none",
            chunks: [Array("id: 7\ndata: a\n\ndata: b\n\n".utf8)],
            events: [Event(data: "a", id: "7"), Event(data: "b", id: "7")],
            lastEventID: "7"
        ),
        EventStreamCase(
            rule: "An id holding NULL is ignored",
            chunks: [Array("id: 1\ndata: a\n\nid: 2\u{0}x\ndata: b\n\n".utf8)],
            events: [Event(data: "a", id: "1"), Event(data: "b", id: "1")],
            lastEventID: "1"
        ),
        EventStreamCase(
            rule: "A block with an id and no data dispatches nothing, and sets the last event ID",
            chunks: [Array("id: 9\n\n".utf8)],
            events: [],
            lastEventID: "9"
        ),
        EventStreamCase(
            rule: "An id in a block the end cuts off doesn't set the last event ID",
            chunks: [Array("id: 1\ndata: a\n\nid: 2\ndata: b\n".utf8)],
            events: [Event(data: "a", id: "1")],
            lastEventID: "1"
        ),
        EventStreamCase(
            rule: "A retry of digits sets the reconnection time though its block dispatches nothing",
            chunks: [Array("retry: 1500\n\n".utf8)],
            events: [],
            reconnectionTime: .milliseconds(1500)
        ),
        EventStreamCase(
            rule: "A retry sets the reconnection time even in a block the end cuts off",
            chunks: [Array("retry: 20\ndata: a".utf8)],
            events: [],
            reconnectionTime: .milliseconds(20)
        ),
        EventStreamCase(
            rule: "A retry holding anything but ASCII digits is ignored",
            chunks: [Array("retry: 1000\nretry: 15a\nretry: -1\nretry: +5\nretry:\nretry: 1.5\nretry:  5\nretry: ５\n\n".utf8)],
            events: [],
            reconnectionTime: .milliseconds(1000)
        ),
        EventStreamCase(
            rule: "A retry of zero is a reconnection time of zero",
            chunks: [Array("retry: 0\n\n".utf8)],
            events: [],
            reconnectionTime: .zero
        ),
        EventStreamCase(
            rule: "A retry of exactly Int64.max milliseconds is taken as it is",
            chunks: [Array("retry: 9223372036854775807\n\n".utf8)],
            events: [],
            reconnectionTime: .milliseconds(Int64.max)
        ),
        EventStreamCase(
            rule: "A retry too large for an Int64, split across chunks, is the event's retry at Int64.max milliseconds",
            chunks: [Array("retry: 9223372036".utf8), Array("854775808000\ndata: x\n\n".utf8)],
            events: [Event(data: "x", retry: .milliseconds(Int64.max))],
            reconnectionTime: .milliseconds(Int64.max)
        ),
        EventStreamCase(
            rule: "A retry in an event's block is the event's retry, and not the next event's",
            chunks: [Array("retry: 250\ndata: x\n\ndata: y\n\n".utf8)],
            events: [Event(data: "x", retry: .milliseconds(250)), Event(data: "y")],
            reconnectionTime: .milliseconds(250)
        ),
        EventStreamCase(
            rule: "Unknown fields, names in another case and names with a leading space are ignored",
            chunks: [Array("Data: x\nfoo: bar\nDATA\n data: y\ndata: z\n\n".utf8)],
            events: [Event(data: "z")]
        ),
        EventStreamCase(
            rule: "A value keeps every colon after the first",
            chunks: [Array("data: a:b: c\n\n".utf8)],
            events: [Event(data: "a:b: c")]
        ),
        EventStreamCase(
            rule: "A comment between fields changes nothing",
            chunks: [Array("data: a\n:keep-alive\ndata: b\n\n".utf8)],
            events: [Event(data: "a\nb")]
        ),
        EventStreamCase(
            rule: "CRLF, CR and LF each end a line",
            chunks: [Array("data: a\r\n\r\ndata: b\r\rdata: c\n\ndata: d\r\n\n".utf8)],
            events: [Event(data: "a"), Event(data: "b"), Event(data: "c"), Event(data: "d")]
        ),
        EventStreamCase(
            rule: "A CR ending one chunk and a LF starting the next end one line, not two",
            chunks: [Array("data: a\r".utf8), Array("\ndata: b\n\n".utf8)],
            events: [Event(data: "a\nb")]
        ),
        EventStreamCase(
            rule: "A CR, an empty chunk, then a LF end one line",
            chunks: [Array("data: a\r".utf8), [], Array("\ndata: b\n\n".utf8)],
            events: [Event(data: "a\nb")]
        ),
        EventStreamCase(
            rule: "A CR ending one chunk and a CR starting the next are a line and a blank line",
            chunks: [Array("data: a\r".utf8), Array("\rdata: b\n\n".utf8)],
            events: [Event(data: "a"), Event(data: "b")]
        ),
        EventStreamCase(
            rule: "A line split across chunks reads whole",
            chunks: [Array("da".utf8), Array("ta: hel".utf8), Array("lo\n".utf8), Array("\n".utf8)],
            events: [Event(data: "hello")]
        ),
        EventStreamCase(
            rule: "A leading byte order mark is dropped",
            chunks: [[0xEF, 0xBB, 0xBF] + Array("data: a\n\n".utf8)],
            events: [Event(data: "a")]
        ),
        EventStreamCase(
            rule: "A byte order mark split across chunks is dropped",
            chunks: [[0xEF], [0xBB], [0xBF] + Array("data: a\n\n".utf8)],
            events: [Event(data: "a")]
        ),
        EventStreamCase(
            rule: "Only one leading byte order mark is dropped: a second starts the first field's name",
            chunks: [[0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF] + Array("data: a\n\ndata: b\n\n".utf8)],
            events: [Event(data: "b")]
        ),
        EventStreamCase(
            rule: "The first two bytes of a byte order mark are kept as the start of the first line, so its field is unknown",
            chunks: [[0xEF, 0xBB] + Array("data: a\n\ndata: b\n\n".utf8)],
            events: [Event(data: "b")]
        ),
        EventStreamCase(
            rule: "The first two bytes of a byte order mark split across chunks are kept as the start of the first line",
            chunks: [[0xEF], [0xBB] + Array("data: a\n\ndata: b\n\n".utf8)],
            events: [Event(data: "b")]
        ),
        EventStreamCase(
            rule: "The first byte of a byte order mark is kept as the start of the first line",
            chunks: [[0xEF] + Array("data: a\n\ndata: b\n\n".utf8)],
            events: [Event(data: "b")]
        ),
        EventStreamCase(
            rule: "A byte order mark inside a value is kept",
            chunks: [Array("data: \u{FEFF}a\n\n".utf8)],
            events: [Event(data: "\u{FEFF}a")]
        ),
        EventStreamCase(
            rule: "A character split across chunks reads whole",
            chunks: [Array("data: caf".utf8) + [0xC3], [0xA9] + Array("\n\n".utf8)],
            events: [Event(data: "café")]
        ),
        EventStreamCase(
            rule: "A byte that isn't UTF-8 reads as U+FFFD",
            chunks: [Array("data: a".utf8) + [0xFF] + Array("b\n\n".utf8)],
            events: [Event(data: "a\u{FFFD}b")]
        ),
        EventStreamCase(
            rule: "The end of the body discards an event without its blank line",
            chunks: [Array("data: a\n\ndata: b\n".utf8)],
            events: [Event(data: "a")]
        ),
        EventStreamCase(
            rule: "An empty body has no events",
            chunks: [],
            events: []
        ),
        EventStreamCase(
            rule: "Blank lines alone dispatch nothing",
            chunks: [Array("\n\n\r\n\r".utf8)],
            events: []
        ),
        EventStreamCase(
            rule: "The spec's four blocks a byte at a time read as they do whole",
            chunks: Array(": test stream\n\ndata: first event\nid: 1\n\ndata:second event\nid\n\ndata:  third event\n\n".utf8).map { [$0] },
            events: [Event(data: "first event", id: "1"), Event(data: "second event"), Event(data: " third event")]
        ),
    ]

    @Test("A stream reads as WHATWG HTML §9.2.6 says", arguments: Self.cases)
    func reads(_ stream: EventStreamCase) async throws {
        let url = #URL("https://example.com/events")
        let expectedEvents = stream.events
        let expectedLastEventID = stream.lastEventID
        let expectedReconnectionTime = stream.reconnectionTime
        let body = HTTPBody(AsyncStream { feed in
            for chunk in stream.chunks {
                feed.yield(ArraySlice(chunk))
            }
            feed.finish()
        }, length: .unknown)
        let streamed = RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: body, url: url)
        let sut = try streamed.serverSentEvents()

        var iterator = sut.makeAsyncIterator()
        var actualEvents: [Event] = []
        while let event = try await iterator.next() {
            actualEvents.append(event)
        }

        #expect(actualEvents == expectedEvents)
        #expect(iterator.lastEventID == expectedLastEventID)
        #expect(iterator.reconnectionTime == expectedReconnectionTime)
    }

    @Test("A retry past what milliseconds in an Int64 hold is the most they hold")
    func retryPastInt64IsClamped() async throws {
        let url = #URL("https://example.com/events")
        let expected: Duration? = .milliseconds(Int64.max)
        let body = HTTPBody("retry: 5\nretry: 9223372036854775808\n\n")
        let streamed = RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: body, url: url)
        let sut = try streamed.serverSentEvents()

        var iterator = sut.makeAsyncIterator()
        while try await iterator.next() != nil {}

        #expect(iterator.reconnectionTime == expected)
    }

    @Test("A stream resumed after an ID starts from it: events without an id carry it until the stream sets another, as browsers do")
    func resumedStreamCarriesTheID() async throws {
        let url = #URL("https://example.com/events")
        let expectedBeforeAnyLine = "41"
        let expected = [Event(data: "a", id: "41"), Event(data: "b", id: "42"), Event(data: "c")]
        let expectedLastEventID = ""
        let body = HTTPBody("data: a\n\nid: 42\ndata: b\n\nid\ndata: c\n\n")
        let streamed = RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: body, url: url)
        let sut = try streamed.serverSentEvents(lastEventID: try LastEventID("41"))

        var iterator = sut.makeAsyncIterator()
        let actualBeforeAnyLine = iterator.lastEventID
        var actual: [Event] = []
        while let event = try await iterator.next() {
            actual.append(event)
        }

        #expect(actualBeforeAnyLine == expectedBeforeAnyLine)
        #expect(actual == expected)
        #expect(iterator.lastEventID == expectedLastEventID)
    }

    @Test("A resumed stream that ends before any blank line keeps the ID it resumed after")
    func resumedStreamEndingEarlyKeepsTheID() async throws {
        let url = #URL("https://example.com/events")
        let expected = "41"
        let body = HTTPBody("id: 99\ndata: cut")
        let streamed = RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: body, url: url)
        let sut = try streamed.serverSentEvents(lastEventID: try LastEventID("41"))

        var iterator = sut.makeAsyncIterator()
        while try await iterator.next() != nil {}

        #expect(iterator.lastEventID == expected)
    }

    @Test("Each event is given as soon as the chunk completing it arrives, before the body ends")
    func eventsArriveWithTheirChunks() async throws {
        let url = #URL("https://example.com/events")
        let expectedFirst = Event(data: "first")
        let expectedSecond = Event(data: "second")
        let (chunks, feed) = AsyncStream.makeStream(of: ArraySlice<UInt8>.self)
        let streamed = RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: HTTPBody(chunks, length: .unknown), url: url)
        let sut = try streamed.serverSentEvents()
        var iterator = sut.makeAsyncIterator()

        feed.yield(ArraySlice("data: first\n\ndata: sec".utf8))
        let actualFirst = try await iterator.next()
        feed.yield(ArraySlice("ond\n\n".utf8))
        let actualSecond = try await iterator.next()
        feed.finish()
        let actualEnd = try await iterator.next()

        #expect(actualFirst == expectedFirst)
        #expect(actualSecond == expectedSecond)
        #expect(actualEnd == nil)
    }

    @Test("A body that throws partway throws from next(), every later call gives nil, and the iterator keeps the last event ID and reconnection time")
    func bodyFailurePartway() async throws {
        struct Dropped: Error, Equatable {}
        let url = #URL("https://example.com/events")
        let expectedFirst = Event(data: "a", id: "3", retry: .milliseconds(500))
        let expectedError = Dropped()
        let expectedLastEventID = "3"
        let expectedReconnectionTime: Duration? = .milliseconds(500)
        let body = HTTPBody(AsyncThrowingStream { feed in
            feed.yield(ArraySlice("retry: 500\nid: 3\ndata: a\n\n".utf8))
            feed.yield(ArraySlice("id: 4\ndata: cut".utf8))
            feed.finish(throwing: Dropped())
        }, length: .unknown)
        let streamed = RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: body, url: url)
        let sut = try streamed.serverSentEvents()
        var iterator = sut.makeAsyncIterator()

        let actualFirst = try await iterator.next()
        func next() async throws {
            _ = try await iterator.next()
        }
        await #expect(throws: expectedError) { try await next() }
        let actualAfter = try await iterator.next()

        #expect(actualFirst == expectedFirst)
        #expect(actualAfter == nil)
        #expect(iterator.lastEventID == expectedLastEventID)
        #expect(iterator.reconnectionTime == expectedReconnectionTime)
    }

    @Test("Each iteration reads the body again from the start, when the body can be read more than once")
    func iteratesAgain() async throws {
        let url = #URL("https://example.com/events")
        let expected = [Event(data: "a", id: "1")]
        let streamed = RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/event-stream"]), body: HTTPBody("id: 1\ndata: a\n\n"), url: url)
        let sut = try streamed.serverSentEvents()

        var first: [Event] = []
        for try await event in sut {
            first.append(event)
        }
        var second: [Event] = []
        for try await event in sut {
            second.append(event)
        }

        #expect(first == expected)
        #expect(second == expected)
    }
}
