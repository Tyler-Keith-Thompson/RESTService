import Afluent
import Clocks
import Foundation
import HTTPTypes
import Logging

// On any unit of work, as `respondToRateLimiting` is: it reads only the errors.
extension AsynchronousUnitOfWork {
    // Built from Afluent's `retry(_:on:_:)`, as `respondToRateLimiting` is: its count is the retry
    // budget and its side effect before each retry is the wait, so the last error is rethrown
    // without waiting for a retry that won't come, and `CancellationError` is never retried. A
    // hand-written loop was rejected, as it would repeat what `retry` does with cancellation and
    // its budget; `retry(_:on:)` with `RESTServiceError` alone was rejected because it retries a
    // request that can't be sent, and any method after a timeout.
    /// Runs this work again after a transport failure, up to `retries` times, each time after the
    /// next backoff of the strategy `backoff` builds.
    ///
    /// A retry runs the whole of this work again, everything upstream of the operator, not just
    /// the request that failed. Whether a method is idempotent is read from that failed request,
    /// which the error carries.
    ///
    /// It retries a failure whose request can be repeated by RFC 9110 §9.2.2, which lets a client
    /// repeat an idempotent request "if a communication failure occurs before the client is able
    /// to read the server's response":
    ///
    /// - ``RESTServiceError/transportFailed(_:request:)`` with ``TransportFailure/notSent``: no
    ///   connection was made, so the request never reached the server and can be sent again
    ///   whatever its method. RFC 9110 lets a client repeat a request it has "some means to
    ///   detect" was never applied.
    /// - ``RESTServiceError/transportFailed(_:request:)`` with ``TransportFailure/timedOut`` or
    ///   ``TransportFailure/connectionLost``, after which the request may have been applied, and
    ///   ``HTTPClientError/requestTimeout``, a 408, for which RFC 9110 §15.5.9 says "the client
    ///   MAY repeat that request". These are retried only for a method RFC 9110 §9.2.2 calls
    ///   idempotent: GET, HEAD, OPTIONS, TRACE, PUT and DELETE. RFC 9110 says a client "SHOULD
    ///   NOT automatically retry a request with a non-idempotent method", so a POST, a PATCH or an
    ///   extension method throws its error unretried unless `retryingNonIdempotentMethods` is
    ///   `true`, for a request the caller knows is safe to repeat (one carrying an idempotency
    ///   key, say).
    ///
    /// An error carrying no request,
    /// such as a mock's `RESTServiceError.transportFailed(.timedOut)` or the constant
    /// `HTTPClientError.requestTimeout`, has no method to call idempotent, so only that opt-in
    /// retries it after a failure that may have left it applied. A mock passes `request:`, or
    /// throws a 408 made with ``HTTPClientError/init(request:response:data:url:)``, to be retried as
    /// a real failure is.
    ///
    /// Every other error passes through unchanged and isn't retried: ``TransportFailure/other``
    /// (a failed certificate check, say), ``RESTServiceError/invalidRequest``,
    /// ``RESTServiceError/notHTTPResponse``, every other error status, 5xx included, and
    /// `CancellationError`. Each retry runs this work again, so the request modifier builds a
    /// fresh request. Each retry logs an `info` record to
    /// ``DependencyInjection/Container/RESTServiceLogger`` as it is sent, with the method, host
    /// and the failure's cause: the ``TransportFailure`` case's name, or `requestTimeout`.
    ///
    /// ```swift
    /// let output = try await client.get(url)
    ///     .retryTransportFailures()
    ///     .execute()
    /// ```
    ///
    /// Each execution starts afresh, with `retries` retries and a strategy `backoff` builds for
    /// it, so one `backoff` closure can be stored and handed to every request. A `timeout`
    /// outside bounds the whole call, and throws `TimeoutError` instead.
    ///
    /// - Parameters:
    ///   - retries: How many times to run this work again; `0` never does. Defaults to `1`, as
    ///     RFC 9110 §9.2.2 says a client "SHOULD NOT automatically retry a failed automatic
    ///     retry".
    ///   - backoff: Builds, once per execution, the strategy that says how long to wait before
    ///     each retry. It waits on ``DependencyInjection/Container/RESTServiceClock``. When the
    ///     strategy declines (its attempts are spent), the retries end. Defaults to an
    ///     `ExponentialBackoffStrategy` starting at 1 second, doubling up to 30 seconds, with full
    ///     jitter, so clients that failed together don't all come back together; RFC 9110 sets
    ///     no wait.
    ///   - retryingNonIdempotentMethods: Whether to retry a request whose method isn't idempotent
    ///     after a failure that may have left it applied. Defaults to `false`.
    /// - Returns: Work that gives the first answer with no error status. It throws the last
    ///   retried error, unchanged, once `retries` are spent or the strategy declines; any other
    ///   error this work throws, unchanged; and `CancellationError` when it is cancelled during a
    ///   wait or a request, sending no further request.
    public func retryTransportFailures<Backoff: BackoffStrategy<AnyClock<Duration>>>(
        retries: UInt = 1,
        backoff: @escaping @Sendable () -> Backoff = {
            ExponentialBackoffStrategy(initialDelay: .seconds(1), maxDelay: .seconds(30), jitter: .full())
        },
        retryingNonIdempotentMethods: Bool = false
    ) -> some AsynchronousUnitOfWork<Success> {
        let dependencies = OperatorDependencies()
        // The strategy, and the retry that spends it, are built inside the work, so every
        // execution gets its own: an `ExponentialBackoffStrategy` is an actor whose count is never
        // reset, and `retry`'s budget lives in its instance. Taking a strategy value was rejected
        // for that reason: one held in a property would be spent across every request.
        return DeferredTask { backoff() }
            .flatMap { strategy in
                self.mapError { error in
                    guard let failure = TransientFailure(error),
                          retryingNonIdempotentMethods || failure.canBeRepeated else { return error }
                    return failure
                }
                .retry(retries, on: TransientFailure.self) { failure in
                    DeferredTask {
                        // The unit turns a backoff's count into a duration; one made with
                        // durations ignores it.
                        let seconds: ClockDurationUnit<AnyClock<Duration>, Int> = { .seconds($0) }
                        guard try await strategy.backoff(clock: dependencies.clock, durationUnit: seconds) else { throw failure }
                        // Logged once the wait is over, as the retry is sent, so a wait that is
                        // cancelled or declined logs nothing. At info, as the retry is a recovery
                        // in progress, not a failure. Giving up logs nothing of its own: the
                        // client already logged the last failure as a notice.
                        dependencies.logger.info("Retrying a request after a transport failure", metadata: failure.logMetadata)
                    }
                }
            }
            .mapError { ($0 as? TransientFailure)?.error ?? $0 }
    }
}

/// A failure to send again, with whether it may have left its request applied.
private struct TransientFailure: Error {
    /// The error that was thrown, which the caller gets back once the retries end.
    let error: any Error
    /// The request that failed, as sent; `nil` for an error carrying no request.
    let request: HTTPRequest?
    /// Why it failed.
    let cause: Cause

    /// The failure to send again for `error`, or `nil` when it isn't one.
    init?(_ error: any Error) {
        if case .transportFailed(let failure, let request) = error as? RESTServiceError,
           let cause = Cause(failure) {
            self.error = error
            self.request = request
            self.cause = cause
        } else if let answered = error as? any HTTPError, HTTPClientError.requestTimeout ~= answered {
            self.error = error
            request = answered.request
            cause = .requestTimeout
        } else {
            return nil
        }
    }

    /// Whether the request can be sent again whatever its method: it never reached the server, or
    /// its method is idempotent (RFC 9110 §9.2.2).
    var canBeRepeated: Bool {
        !cause.mayHaveBeenApplied || request?.method.isIdempotent == true
    }
}

extension TransientFailure {
    // The method and host, as the client logs them, and never the path, query or fields.
    fileprivate var logMetadata: Logger.Metadata {
        [
            "method": "\(request?.method.rawValue ?? "")",
            "host": "\(request?.url?.host ?? "")",
            "cause": "\(cause.rawValue)",
        ]
    }
}

extension TransientFailure {
    // Named after the TransportFailure case, whose name is the log's cause. `other` is no cause:
    // whether its request reached the server isn't known, and it often fails the same way every
    // time (a failed certificate check).
    /// Why a request failed, as far as a retry needs to know.
    enum Cause: String {
        /// No connection was made, so the server never received the request.
        case notSent
        /// The exchange took longer than the transport allows.
        case timedOut
        /// The connection was lost during the exchange.
        case connectionLost
        /// The server answered 408 Request Timeout (RFC 9110 §15.5.9).
        case requestTimeout

        /// The cause of `failure`, or `nil` when it isn't retried.
        init?(_ failure: TransportFailure) {
            switch failure {
            case .notSent: self = .notSent
            case .timedOut: self = .timedOut
            case .connectionLost: self = .connectionLost
            case .other: return nil
            }
        }

        /// Whether the request may have reached the server and been applied before it failed.
        var mayHaveBeenApplied: Bool {
            switch self {
            case .notSent: false
            case .timedOut, .connectionLost, .requestTimeout: true
            }
        }
    }
}
