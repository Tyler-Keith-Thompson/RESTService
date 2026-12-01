import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import RESTService

extension URLError {
    // URLSession reports the cancellation of its task as URLError(.cancelled), so when the task
    // sending the request is cancelled, the caller gets the CancellationError cancellation means
    // everywhere else, which Afluent's `retry` never retries. A URLError(.cancelled) the task
    // didn't ask for (the session was invalidated) is a failure like any other. So this is read in
    // the task that sends the request or reads its body, never in a delegate's callback, where
    // `Task.isCancelled` says nothing about that task.
    //
    // Only the codes Apple documents as no connection made count as never sent: a failed TLS
    // handshake (`secureConnectionFailed`) is left out, as Apple doesn't say whether the request
    // was written, and so is a code that fails the same way every time (`badURL`,
    // `appTransportSecurityRequiresSecureConnection`).
    /// The error the transport throws for this one: `CancellationError` for a cancellation the
    /// current task asked for, and otherwise the ``RESTService/TransportFailure`` its code means.
    var failure: any Error {
        switch code {
        case .cancelled where Task.isCancelled: CancellationError()
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .notConnectedToInternet,
             .dataNotAllowed, .internationalRoamingOff, .callIsActive: TransportFailure.notSent
        case .timedOut: TransportFailure.timedOut
        case .networkConnectionLost: TransportFailure.connectionLost
        default: TransportFailure.other
        }
    }
}
