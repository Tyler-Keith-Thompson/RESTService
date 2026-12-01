// Categories rather than a transport's own codes: what a caller acts on is whether the request may
// have reached the server, which decides whether it can be sent again (RFC 9110 §9.2.2), and
// every transport can say that much in the same words. A transport's finer codes stay inside it.
/// Why a transport failed to deliver a request or its response.
///
/// ``RESTServiceError/transportFailed(_:request:)`` carries it.
public enum TransportFailure: Error, Hashable, Sendable {
    /// The request was never sent: no connection to the server was made, so the server never
    /// received it. The host name didn't resolve, the host refused the connection, or the device
    /// is offline.
    case notSent
    /// The exchange took longer than the transport allows, so the request may have reached the
    /// server and been applied.
    case timedOut
    /// The connection was lost during the exchange, so the request may have reached the server and
    /// been applied.
    case connectionLost
    /// Any other failure, such as a failed TLS handshake or a response the transport couldn't
    /// read. Whether the request reached the server isn't known.
    case other
}
