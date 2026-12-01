import Foundation
import HTTPTypes
import OpenAPIRuntime

// An extension method built on streamRequest, not a requirement: a mock stubs streamRequest and
// this reaches it. The events are handed to a closure that runs inside the work, as streamRequest
// hands its response, so cancelling the work stops the stream, and the work's output is what the
// closure returns. Returning a sequence of events from the work was rejected for the reason
// streamRequest gives: the transfer would outlive the work. Reconnecting was left out, as WHATWG
// HTML §9.2.3's reconnection is an event source's, and a caller composes its own from the
// iterator's last event ID and reconnection time.
extension RESTService {
    /// A request for an event stream at `url`, whose server-sent events `consumingEvents` reads as
    /// they arrive.
    ///
    /// The request is built as ``streamRequest(_:method:body:requestModifier:consumingResponse:)``
    /// builds one, with three header fields set before `requestModifier` runs, replacing any the
    /// configuration's defaults have: `Accept: text/event-stream`, which WHATWG HTML §9.2.2 lets an
    /// event source send; `Cache-Control: no-cache`, which Fetch §4.6 adds for the event source's
    /// "no-store" cache mode, so no cache answers with a stored stream; and, when `lastEventID` is
    /// given, `Last-Event-ID` (§9.2.3). Fetch's `Pragma: no-cache` is left out, as RFC 9111 §5.4
    /// deprecates `Pragma`.
    ///
    /// ```swift
    /// let work = client.serverSentEvents(url) { events in
    ///     for try await event in events {
    ///         print(event.type, event.data)
    ///     }
    /// }
    /// ```
    ///
    /// Nothing reconnects when the stream ends or fails. To resume, iterate `events` by hand and
    /// keep its iterator's ``ServerSentEventSequence/Iterator/lastEventID`` and
    /// ``ServerSentEventSequence/Iterator/reconnectionTime``, then make the request again with
    /// that ID after that time. Afluent's `retry` on the work is no resume: it sends the
    /// `lastEventID` the work was built with again, so the events after it arrive again. To
    /// resume, build new work with the iterator's last event ID.
    ///
    /// - Parameters:
    ///   - url: The URL of the event stream.
    ///   - method: The request's method; GET by default, as an event source sends.
    ///   - body: The request's body, sent as it is read; none by default.
    ///   - lastEventID: The last event ID of an earlier stream, sent in `Last-Event-ID` so the
    ///     server resumes after it, and carried by events until the stream sets another; none by
    ///     default.
    ///   - requestModifier: Runs on every execution, before the request is sent, given the request
    ///     with the fields above; by default it returns the request unchanged.
    ///   - consumingEvents: Runs on every execution that gets an event stream, with its events as
    ///     they arrive. Read the events inside it, and don't return or keep the sequence: once it
    ///     has returned, cancelling the work no longer stops the transfer.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives what `consumingEvents` returns. It throws as
    ///   ``streamRequest(_:method:body:requestModifier:consumingResponse:)`` does, and
    ///   ``NotEventStream`` for a 1xx, 2xx or 3xx response other than a 200 with a `Content-Type`
    ///   of `text/event-stream`, before `consumingEvents` runs.
    public func serverSentEvents<Output: Sendable>(
        _ url: URL,
        method: HTTPRequest.Method = .get,
        body: HTTPBody? = nil,
        lastEventID: LastEventID? = nil,
        requestModifier: @escaping RequestModifier = { $0 },
        consumingEvents: @escaping @Sendable (ServerSentEventSequence) async throws -> Output
    ) -> any AsynchronousUnitOfWork<Output> {
        streamRequest(url, method: method, body: body, requestModifier: { request in
            try await requestModifier(request.requestingEventStream(after: lastEventID))
        }) { streamed in
            try await consumingEvents(streamed.serverSentEvents(lastEventID: lastEventID))
        }
    }
}

extension HTTPRequest {
    /// The request with the header fields an event source's request carries, replacing any of
    /// those it had.
    fileprivate func requestingEventStream(after lastEventID: LastEventID?) -> HTTPRequest {
        var request = self
        request.headerFields[.accept] = MediaType.textEventStream.fieldValue
        request.headerFields.setValue(CacheControl([.noCache()]))
        if let lastEventID {
            request.headerFields.setValue(lastEventID)
        }
        return request
    }
}
