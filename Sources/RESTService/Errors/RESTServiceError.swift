import Foundation
import HTTPTypes

/// Why a ``RESTService/RESTService`` request gave no response.
///
/// A response with an error status is not one of these: a 4xx throws ``HTTPClientError`` and a
/// 5xx ``HTTPServerError``, each carrying the request, the response and its body. Cancellation is not one of these cases
/// either; work cancelled while it runs throws `CancellationError`.
public enum RESTServiceError: Error, Hashable, Sendable {
    // The request is carried for the reason an error status carries it: its method says whether
    // the request may be repeated (RFC 9110 §9.2.2), which `retryTransportFailures` reads.
    // Optional, and `nil` by default, so a mock can throw `.transportFailed(.timedOut)` as it
    // throws a status constant; making it required was rejected, as a mock would then have to
    // build a request it has no use for.
    /// The transport failed to deliver the request or its response, for the reason `failure`
    /// gives, such as ``TransportFailure/timedOut`` or ``TransportFailure/notSent``.
    ///
    /// `request` is the request that failed, as it was sent, after the request modifier ran; a
    /// ``RESTService/RESTService`` request always carries it, and it is `nil` for one made
    /// without, such as a mock's `.transportFailed(.timedOut)`.
    case transportFailed(TransportFailure, request: HTTPRequest? = nil)
    /// The answer was not an HTTP response, so it has no status.
    case notHTTPResponse
    /// The request can't be sent: its URL has no scheme, it is a CONNECT, a TRACE with a
    /// non-empty body (RFC 9110 §9.3.8), or an OPTIONS with a non-empty body and no
    /// `Content-Type` that is a valid ``MediaType`` (§9.3.7), it carries `Bearer` credentials to an
    /// `http` URL whose host isn't a loopback host (RFC 6750 §5.3), or the transport can't send
    /// the request the request modifier returns, such as one with no host.
    ///
    /// A CONNECT, extended or not, is never sent: RFC 9110 §9.3.6 gives it a request-target
    /// "consisting of only the host and port number of the tunnel destination", and the tunnel it
    /// opens is no body the work could answer with.
    case invalidRequest
}

extension RESTServiceError: CustomStringConvertible {
    // The case, the failure's category and the method alone, as HTTPError's description: the
    // request's path, query and header fields may hold user data (an account ID, an email
    // address, a token), and an error is often logged or shown with `"\(error)"`.
    /// The error's case, with a transport failure's category and the request's method, such as
    /// `RESTServiceError.transportFailed(timedOut, GET)`; a failure without a request has no
    /// method.
    public var description: String {
        switch self {
        case .transportFailed(let failure, let request):
            let details = ["\(failure)"] + (request.map { [$0.method.rawValue] } ?? [])
            return "\(Self.self).transportFailed(\(details.joined(separator: ", ")))"
        case .notHTTPResponse:
            return "\(Self.self).notHTTPResponse"
        case .invalidRequest:
            return "\(Self.self).invalidRequest"
        }
    }
}
