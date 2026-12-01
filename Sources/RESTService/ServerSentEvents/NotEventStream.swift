/// A response that is not an event stream: its status is not 200 (OK), or its `Content-Type` is
/// absent, malformed or not `text/event-stream`.
///
/// WHATWG HTML §9.2.2 has an event source "fail the connection" for such a response, which ends
/// it without reconnecting, so a caller that reconnects stops when it catches this.
/// ``RESTServiceStreamedResponse/serverSentEvents(lastEventID:)`` throws it.
public struct NotEventStream: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
