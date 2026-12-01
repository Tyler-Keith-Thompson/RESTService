import HTTPTypes

// A method on the response rather than on its body, so the status and Content-Type are checked
// before a byte is read, as WHATWG HTML §9.2.2's processing of the response does. Reading the
// events of any body, unchecked, was rejected: it would let a JSON error or an HTML login page
// read as a stream with no events.
extension RESTServiceStreamedResponse {
    /// The server-sent events of the response's body, once the response is checked to be an
    /// event stream.
    ///
    /// The response must be what WHATWG HTML §9.2.2 has an event source accept: status 200 (OK),
    /// and a `Content-Type` whose type and subtype are `text/event-stream`, compared
    /// case-insensitively. Its parameters aren't read, as a stream is always UTF-8 (§9.2.5), so
    /// `text/event-stream; charset=utf-8` is accepted.
    ///
    /// Read the events inside the closure that was given the response, and don't return or keep
    /// the sequence: once that closure has returned, cancelling its work no longer stops the
    /// transfer.
    ///
    /// ```swift
    /// let count = try await client.streamRequest(url) { streamed in
    ///     var count = 0
    ///     for try await _ in try streamed.serverSentEvents() {
    ///         count += 1
    ///     }
    ///     return count
    /// }
    /// .execute()
    /// ```
    ///
    /// - Parameter lastEventID: The last event ID the request resumed after, as sent in its
    ///   `Last-Event-ID`, which events carry until the stream sets another; none by default.
    /// - Returns: The events, read from ``body`` as they are iterated.
    /// - Throws: ``NotEventStream`` when the status isn't 200, or the `Content-Type` is absent,
    ///   malformed (``MediaType`` can't parse it, as when it is sent more than once) or another
    ///   media type. WHATWG HTML §9.2.2 has an event source fail the connection then, which ends
    ///   it without reconnecting.
    /// - Complexity: O(*n*), where *n* is the length of the `Content-Type` field.
    public func serverSentEvents(lastEventID: LastEventID? = nil) throws(NotEventStream) -> ServerSentEventSequence {
        // "if res's status is not 200, or if res's `Content-Type` is not `text/event-stream`,
        // then fail the connection" (WHATWG HTML §9.2.2).
        guard response.status.code == 200,
              let mediaType = try? response.headerFields.value(MediaType.self),
              mediaType.isEventStream else { throw NotEventStream() }
        return ServerSentEventSequence(body, resumingAfter: lastEventID)
    }
}

extension MediaType {
    /// Whether the type and subtype are `text/event-stream`, compared case-insensitively (RFC 9110
    /// §8.3.1), whatever the parameters.
    fileprivate var isEventStream: Bool {
        type.asciiLowercased == MediaType.textEventStream.type && subtype.asciiLowercased == MediaType.textEventStream.subtype
    }
}
