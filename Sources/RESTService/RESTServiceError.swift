import Foundation

/// Why a ``RESTService/RESTService`` request gave no response.
///
/// A response with an error status is not one of these: a 4xx throws ``HTTPClientError`` and a
/// 5xx ``HTTPServerError``, each carrying the request, the response and its body. Cancellation is not one of these cases
/// either; work cancelled while it runs throws `CancellationError`.
public enum RESTServiceError: Error, Hashable, Sendable {
    // The URLError payload departs from the payload-free rule on purpose: a transport failure's
    // code (timed out, offline, connection lost) is the information callers act on, to retry,
    // to show that the device is offline, and folding the codes into cases of this enum would
    // copy URLError's vocabulary without adding to it.
    /// The session failed to deliver the request or its response, with this error; its `code`
    /// says why, such as `.timedOut` or `.notConnectedToInternet`.
    ///
    /// Match on the error's `code`: a `URLError` compares its `userInfo` too, which holds the
    /// failing URL, so `.transportFailed(URLError(.timedOut))` never equals a thrown one.
    case transportFailed(URLError)
    /// The answer was not an HTTP response, so it has no status.
    case notHTTPResponse
    /// The request can't be sent: its URL has no scheme, or the request the request modifier
    /// returns has no scheme, host or path, is an OPTIONS request for `*`, is an extended
    /// CONNECT, or is a TRACE with a non-empty body (RFC 9110 §9.3.8).
    case invalidRequest
}
