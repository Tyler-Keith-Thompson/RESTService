import Foundation
import HTTPTypes

/// Why a ``RESTService/RESTService`` request gave no response.
///
/// A response with an error status is not one of these: a 4xx throws ``HTTPClientError`` and a
/// 5xx ``HTTPServerError``, each carrying the request, the response and its body. Cancellation is not one of these cases
/// either; work cancelled while it runs throws `CancellationError`.
public enum RESTServiceError: Error, Hashable, Sendable {
    // The URLError payload departs from the payload-free rule on purpose: a transport failure's
    // code (timed out, offline, connection lost) is the information callers act on, to retry,
    // to show that the device is offline, and folding the codes into cases of this enum would
    // copy URLError's vocabulary without adding to it. The request is carried for the same reason
    // an error status carries it: its method says whether the request may be repeated (RFC 9110
    // §9.2.2), which `retryTransportFailures` reads. Optional, and `nil` by default, so a mock can
    // throw `.transportFailed(URLError(.timedOut))` as it throws a status constant; making it
    // required was rejected, as a mock would then have to build a request it has no use for.
    // Carrying the request inside the URLError's `userInfo` was rejected too: a value only one
    // operator knows to look for is hidden from every other caller.
    /// The session failed to deliver the request or its response, with this error; its `code`
    /// says why, such as `.timedOut` or `.notConnectedToInternet`.
    ///
    /// `request` is the request that failed, as it was sent, after the request modifier ran; a
    /// ``RESTService/RESTService`` request always carries it, and it is `nil` for one made
    /// without, such as a mock's `.transportFailed(URLError(.timedOut))`.
    ///
    /// Match on the error's `code`: a `URLError` compares its `userInfo` too, which holds the
    /// failing URL, so `.transportFailed(URLError(.timedOut))` never equals a thrown one.
    case transportFailed(URLError, request: HTTPRequest? = nil)
    /// The answer was not an HTTP response, so it has no status.
    case notHTTPResponse
    /// The request can't be sent: its URL has no scheme, or the request the request modifier
    /// returns has no scheme, host or path, is an OPTIONS request for `*`, is a CONNECT, or is a
    /// TRACE with a non-empty body (RFC 9110 §9.3.8).
    ///
    /// A CONNECT, extended or not, is never sent: RFC 9110 §9.3.6 gives it a request-target
    /// "consisting of only the host and port number of the tunnel destination", and RFC 9112
    /// §3.2.3 says a client "MUST send only the host and port". URLSession sends every method to a
    /// URL's path and can't send that form, and the work can't carry a tunnel.
    case invalidRequest
}

extension RESTServiceError: CustomStringConvertible {
    // The case, the URLError's code and the method alone, as HTTPError's description: the
    // URLError's `userInfo` holds the failing URL, and the request its path, query and header
    // fields, any of which may hold user data (an account ID, an email address, a token), and an
    // error is often logged or shown with `"\(error)"`. The code as its raw value, the number
    // Foundation's URL Loading System error codes list.
    /// The error's case, with a transport failure's `URLError` code and the request's method,
    /// such as `RESTServiceError.transportFailed(-1001, GET)`; a failure without a request has no
    /// method.
    public var description: String {
        switch self {
        case .transportFailed(let failure, let request):
            let details = ["\(failure.code.rawValue)"] + (request.map { [$0.method.rawValue] } ?? [])
            return "\(Self.self).transportFailed(\(details.joined(separator: ", ")))"
        case .notHTTPResponse:
            return "\(Self.self).notHTTPResponse"
        case .invalidRequest:
            return "\(Self.self).invalidRequest"
        }
    }
}
