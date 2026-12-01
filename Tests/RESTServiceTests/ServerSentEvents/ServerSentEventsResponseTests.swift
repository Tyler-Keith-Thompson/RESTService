// Which responses are event streams: WHATWG HTML §9.2.2 has an event source fail the connection
// for a status other than 200 or a Content-Type other than text/event-stream, so
// serverSentEvents() throws NotEventStream for those before reading the body.

import Foundation
import HTTPTypes
import RESTService
import Testing
import URLMacro

/// A response's head and whether it is an event stream.
struct EventStreamHead: Sendable, CustomTestStringConvertible {
    let rule: String
    let status: Int
    let contentTypes: [String]
    let isEventStream: Bool

    var testDescription: String { rule }
}

@Suite("ServerSentEventSequence: which responses are event streams")
struct ServerSentEventsResponseTests {
    static let heads: [EventStreamHead] = [
        EventStreamHead(rule: "200 with text/event-stream is an event stream", status: 200, contentTypes: ["text/event-stream"], isEventStream: true),
        EventStreamHead(rule: "The media type compares case-insensitively and its parameters aren't read", status: 200, contentTypes: ["Text/Event-Stream; charset=utf-8"], isEventStream: true),
        EventStreamHead(rule: "A charset other than UTF-8 is still an event stream, read as UTF-8", status: 200, contentTypes: ["text/event-stream;charset=iso-8859-1"], isEventStream: true),
        EventStreamHead(rule: "Spaces around the media type are allowed", status: 200, contentTypes: [" text/event-stream "], isEventStream: true),
        EventStreamHead(rule: "201 is not an event stream", status: 201, contentTypes: ["text/event-stream"], isEventStream: false),
        EventStreamHead(rule: "204 is not an event stream", status: 204, contentTypes: ["text/event-stream"], isEventStream: false),
        EventStreamHead(rule: "A 3xx that reaches the caller is not an event stream", status: 304, contentTypes: ["text/event-stream"], isEventStream: false),
        EventStreamHead(rule: "No Content-Type is not an event stream", status: 200, contentTypes: [], isEventStream: false),
        EventStreamHead(rule: "Another media type is not an event stream", status: 200, contentTypes: ["application/json"], isEventStream: false),
        EventStreamHead(rule: "A subtype that only starts with event-stream is not an event stream", status: 200, contentTypes: ["text/event-streams"], isEventStream: false),
        EventStreamHead(rule: "A semicolon with no parameter after it leaves text/event-stream (RFC 9110 §5.6.6)", status: 200, contentTypes: ["text/event-stream;"], isEventStream: true),
        EventStreamHead(rule: "A malformed Content-Type is not an event stream", status: 200, contentTypes: ["text/"], isEventStream: false),
        EventStreamHead(rule: "A Content-Type sent twice is not an event stream", status: 200, contentTypes: ["text/event-stream", "text/event-stream"], isEventStream: false),
    ]

    @Test("A response is an event stream only with status 200 and Content-Type text/event-stream", arguments: Self.heads)
    func checksHead(_ head: EventStreamHead) {
        let url = #URL("https://example.com/events")
        let expected = head.isEventStream
        var fields = HTTPFields()
        for contentType in head.contentTypes {
            fields.append(HTTPField(name: .contentType, value: contentType))
        }
        let sut = RESTServiceStreamedResponse(response: HTTPResponse(status: .init(code: head.status), headerFields: fields), body: HTTPBody(), url: url)

        let actual: Bool
        do {
            _ = try sut.serverSentEvents()
            actual = true
        } catch {
            actual = false
        }

        #expect(actual == expected)
    }

    @Test("A response that isn't an event stream throws NotEventStream")
    func throwsNotEventStream() {
        let url = #URL("https://example.com/events")
        let expected = NotEventStream()
        let sut = RESTServiceStreamedResponse(response: HTTPResponse(status: .ok, headerFields: [.contentType: "text/html"]), body: HTTPBody(), url: url)

        #expect(throws: expected) { try sut.serverSentEvents() }
    }
}
