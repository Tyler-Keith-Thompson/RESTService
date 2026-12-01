# Receiving server-sent events

Read a `text/event-stream` response as a sequence of events, each as soon as it arrives, and
resume a dropped stream where it left off.

## Overview

A server that pushes updates over HTTP sends them as server-sent events: a response that never
quite ends, whose body is a stream of small text blocks (WHATWG HTML §9.2). Call
``RESTService/serverSentEvents(_:method:body:lastEventID:requestModifier:consumingEvents:)``
and read the events in the closure you pass it. It gets a ``ServerSentEventSequence``, which gives
each `Event` as soon as the bytes that complete it arrive. What the closure returns is the work's
output.

```swift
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
```

An `Event` has the four things a block of the stream can say. Its `type` comes from an `event:`
field and is `"message"` without one. Its `data` joins the block's `data:` lines with line feeds.
Its `id` is the stream's last event ID when the event arrived, or `nil` while there is none, and
its `retry` is the reconnection time a `retry:` field in its block set.

The stream is read as §9.2.6 says. Lines end at CRLF, LF or CR, wherever the chunks that carry
them are split. A line starting with a colon is a comment, used to keep a connection alive. A
field's name runs up to the first colon, and its value starts after it, less one space. A line
with no colon is a field with an empty value, and a field with any other name is ignored. A blank
line ends a block, which becomes an event only if it had a `data:` field. When the body ends, a
block without its blank line is discarded. The bytes are UTF-8, and one leading byte order mark
is dropped.

The work runs as ``RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)``
does: the stream lasts as long as the closure reads it, and cancelling the work, or the task
executing it, ends the stream with `CancellationError`. <doc:StreamingBodies> has the details.

### The request and the response

The request is built as every other one is, from the configuration's base URL and header fields
and your request modifier. Before the modifier runs, three fields are set, replacing any the
configuration's defaults have. `Accept: text/event-stream` asks for a stream, which an event source
may send (§9.2.2). `Cache-Control: no-cache` keeps a cache from answering with a stored stream,
as Fetch does for an event source's request. ``LastEventID``, when you pass one, asks the server
to resume after that event (§9.2.4). The modifier sees all three and may change them.

The method is GET unless you pass another, and a body is sent as it is read, so an API that
streams its answer to a POST works the same way.

A 4xx or 5xx throws ``HTTPClientError`` or ``HTTPServerError``, as every request does. Any other
response must be what an event source accepts: status 200, and a `Content-Type` of
`text/event-stream`, in any case and with any parameters. Otherwise the work throws
``NotEventStream`` before your closure runs. That includes a 204, the status a server sends to
tell a client to stop. §9.2.2 has an event source give up for good on such a response, rather
than reconnect.

### Resuming a dropped stream

Nothing reconnects on its own. When a stream ends or its connection drops, the work ends, and
what to do next is yours: show the failure, retry at once, or resume. To resume, iterate the
events by hand and keep two things from the iterator. Its
``ServerSentEventSequence/Iterator/lastEventID`` is the ID of the last block the stream finished,
which you send back as a ``LastEventID`` so the server resumes after it. Its
``ServerSentEventSequence/Iterator/reconnectionTime`` is the wait the server asked for in a
`retry:` field, or `nil` if it sent none.

Afluent's `retry` on the work doesn't resume. It sends the `lastEventID` the work was built with
again, so the events after that ID arrive again. To resume, build new work with the iterator's
last event ID, as `follow` does.

```swift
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
```

The loop resumes after a dropped connection and after a stream the server ended, as an event
source does. It stops on ``NotEventStream``, an error status or any other error, and when its
task is cancelled. It also stops with ``MalformedLastEventID`` when the stream set an ID that HTTP
can't carry, such as one starting with a space, rather than resume from the start and repeat
events. Pass it the clock registered on `Container`, such as `Container.RESTServiceClock()`, so a
test can replace it with a `TestClock`.

An empty ID becomes `nil`, so no `Last-Event-ID` is sent when the stream had none or the server
cleared it with an empty `id:` field. A stream resumed after an ID starts from it:
until the stream sends an `id:` of its own, its events carry the ID it resumed after, as they do
in a browser.

### Reading the events of a streamed response

When you need the response's header fields too, call
``RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)`` and read its
events with ``RESTServiceStreamedResponse/serverSentEvents(lastEventID:)``, which checks the
status and `Content-Type` the same way. Set the request's `Accept` in its modifier yourself.

### How each transport streams

Over AsyncHTTPClient each event arrives as soon as the server sends it. Over a `URLSession` on
Apple platforms it does too, as long as the response states its `Content-Type`. On Linux the
URLSession transport collects the whole body before your closure runs, so the events arrive only
once the stream has ended, and a dropped connection throws before any of them do. To follow a
stream on Linux, send over RESTServiceAsyncHTTPClient.

### Testing code that reads events

Replace the transport, as <doc:TestingCodeThatUsesTheClient> does, and stub
``RESTServiceTransport/stream(_:body:)`` with a ``RESTServiceStreamedResponse`` whose
`Content-Type` is `text/event-stream` and whose body is the stream's text, or a stream the test
feeds so it decides when each event arrives.
