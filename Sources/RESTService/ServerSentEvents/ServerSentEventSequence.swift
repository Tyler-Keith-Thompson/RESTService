import EventStream
import OpenAPIRuntime

// The bytes are interpreted by SSEService's EventStreamParser (its EventStream module, which
// depends on nothing), not by a parser of this package's: it follows WHATWG HTML §9.2.6 line by
// line, takes chunks split anywhere (a CR ending one chunk and its LF starting the next, a
// character or a byte order mark split between chunks), and is the owner's. Two others were
// rejected. swift-openapi-runtime's `asDecodedServerSentEvents()`, already a dependency,
// dispatches a block with no `data:` field, drops a field without a colon, keeps an `id:` holding
// NULL, forgets the last event ID after each event and reads `retry:` with a sign. One written
// here with swift-parsing would be a second copy of the owner's, and swift-parsing reads a whole
// input in memory, so the framing across chunks would be hand-written anyway.
//
// A sequence of this package's over the parser, rather than SSEService's AsyncEventSequence
// (`body.events`): that one's iterator exposes the last event ID and reconnection time, but always
// starts its parser's last event ID empty, and nothing can seed it with the ID a resumed stream
// starts from. Feeding it a made-up `id:` block first was rejected too: it would move the body's
// own byte order mark off the start of the stream, where §9.2.5 drops it. Ours can go once
// AsyncEventSequence takes a last event ID to start from.
//
// Not Sendable, so the compiler refuses a closure that returns the sequence from its work or sends
// it to another task, where reading it would outlive the work.
/// The server-sent events of a `text/event-stream` body, each given as soon as the chunk that
/// completes it arrives.
///
/// ``RESTServiceStreamedResponse/serverSentEvents(lastEventID:)`` makes one from a response, and
/// ``RESTService/serverSentEvents(_:method:body:lastEventID:requestModifier:consumingEvents:)``
/// hands one to its closure. Each element is an `Event` (from SSEService's EventStream module):
/// its `type` (the `event:` field, `"message"` without one), its `data` (the `data:` lines joined
/// with line feeds), its `id` (the last event ID when it was dispatched, `nil` when empty) and its
/// `retry` (the reconnection time from a `retry:` field of its own block).
///
/// The body is read as WHATWG HTML §9.2.5 and §9.2.6 say: decoded as UTF-8 with one leading byte
/// order mark dropped, split into lines at CRLF, LF or CR, a line starting with a colon ignored as
/// a comment, a field's name before the first colon and its value after it (less one leading
/// space), a line with no colon a field with an empty value, and unknown fields ignored. A blank
/// line dispatches the event built since the last one, unless no `data:` field came. When the body
/// ends, the event not yet dispatched is discarded, and the sequence ends.
///
/// A stream resumed after a ``LastEventID`` starts its last event ID buffer at that ID, so an event
/// with no `id:` field of its own carries it until the stream sets another. §9.2.6 starts every
/// stream's buffer empty, but §9.2.3 keeps an event source's last event ID across connections, and
/// browsers start a reconnected stream's buffer at it (Chromium's `EventSourceParser`), so a
/// stream that sets no ID before its first event keeps the one it resumed after.
///
/// Nothing reconnects. The iterator holds what a caller needs to: ``Iterator/lastEventID``, to
/// send in ``LastEventID``, and ``Iterator/reconnectionTime``, to wait before the next request.
///
/// Read the events inside the closure that was given the sequence, and don't return or keep the
/// sequence: once that closure has returned, cancelling its work no longer stops the transfer.
public struct ServerSentEventSequence: AsyncSequence {
    public typealias Element = Event
    public typealias Failure = any Error

    /// The response's body.
    private let body: HTTPBody
    /// The last event ID the stream starts from: the one the request resumed after, or empty.
    private let resumedLastEventID: String

    /// The events of `body`, a stream resumed after `lastEventID`.
    init(_ body: HTTPBody, resumingAfter lastEventID: LastEventID?) {
        self.body = body
        resumedLastEventID = lastEventID?.id ?? ""
    }

    public func makeAsyncIterator() -> Iterator {
        Iterator(chunks: body.makeAsyncIterator(), lastEventID: resumedLastEventID)
    }

    /// Reads the body a chunk at a time, giving each event as its chunk completes it, and holds
    /// the stream's last event ID and reconnection time.
    ///
    /// Iterate it by hand to read them once the stream ends or fails, such as in a `defer`:
    ///
    /// ```swift
    /// var iterator = events.makeAsyncIterator()
    /// defer { lastEventID = iterator.lastEventID }
    /// while let event = try await iterator.next() {
    ///     show(event)
    /// }
    /// ```
    public struct Iterator: AsyncIteratorProtocol {
        /// The body's chunks, or `nil` once the body has ended or thrown.
        private var chunks: HTTPBody.Iterator?
        private var parser: EventStreamParser
        /// The events of the last chunk not yet given; one chunk can complete several.
        private var pending = [Event]().makeIterator()

        fileprivate init(chunks: HTTPBody.Iterator, lastEventID: String) {
            self.chunks = chunks
            parser = EventStreamParser(lastEventID: lastEventID)
        }

        /// The stream's last event ID: the most recent `id:` field's value as of the last blank
        /// line, or the ID the stream resumed after until one comes. Empty when there is neither,
        /// or the stream set an empty one.
        ///
        /// WHATWG HTML §9.2.6 sets it at every blank line, so a block with an `id:` field and no
        /// `data:` sets it without dispatching an event. An `id:` field whose value holds U+0000
        /// NULL is ignored, and one in a block the stream ended before is discarded with it.
        ///
        /// A stream may set an ID that HTTP can't carry: one starting or ending with a space or
        /// tab, or holding a control character such as U+0001. ``LastEventID`` throws
        /// ``MalformedLastEventID`` for it, so check for that rather than reading it with `try?`,
        /// which would give `nil` and resume the stream from its start.
        public var lastEventID: String { parser.lastEventID }

        /// The reconnection time from the stream's most recent valid `retry:` field, or `nil`
        /// when it has had none.
        ///
        /// WHATWG HTML §9.2.6 sets it as soon as the field is read, whether or not its block is
        /// dispatched or completed. A `retry:` value holding anything but ASCII digits is ignored,
        /// and one past 9223372036854775807 milliseconds, which §9.2.6 doesn't bound, is that many
        /// milliseconds.
        public var reconnectionTime: Duration? { parser.reconnectionTime }

        /// The next event, reading only as many chunks as it takes to complete it.
        ///
        /// - Returns: The next event, or `nil` once the body has ended, discarding the event it
        ///   ended in the middle of.
        /// - Throws: What the body throws, such as ``RESTServiceError/transportFailed(_:request:)``
        ///   for a connection lost partway, or `CancellationError` when the task is cancelled, even
        ///   when the body ends then without throwing. Every call after that returns `nil`.
        /// - Complexity: O(*n*) in the bytes of the chunks read.
        public mutating func next() async throws -> Event? {
            while true {
                if let event = pending.next() {
                    return event
                }
                guard var reading = chunks else { return nil }
                let chunk: HTTPBody.ByteChunk?
                do {
                    chunk = try await reading.next()
                } catch {
                    end()
                    throw error
                }
                guard let chunk else {
                    end()
                    // A body may end with nil when its task is cancelled, as an
                    // AsyncThrowingStream does, so a stream cut short isn't taken for one the
                    // server ended.
                    try Task.checkCancellation()
                    return nil
                }
                chunks = reading
                // The parser has no maximum line length, so it never throws LineTooLong. Were it
                // to, the error reaches the caller through next(), which already throws any
                // Error, and the stream ends, rather than a trap firing.
                do {
                    pending = try parser.parse(chunk).makeIterator()
                } catch {
                    end()
                    throw error
                }
            }
        }

        /// Stops reading the body and discards the event not yet dispatched (WHATWG HTML §9.2.6:
        /// "Once the end of the file is reached, any pending data must be discarded").
        private mutating func end() {
            chunks = nil
            parser.finish()
        }
    }
}
