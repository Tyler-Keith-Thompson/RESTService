import Afluent
import Clocks
import Foundation
import HTTPTypes
import HTTPTypesFoundation
import Logging

// On any unit of work, not only a request's: it reads only the errors, so it applies as well to a
// streamed request's output, or to a generated OpenAPI client's call (RESTServiceOpenAPI).
extension AsynchronousUnitOfWork {
    // Built from Afluent's `retry(_:on:_:)`, whose count is the retry budget and whose side effect
    // before each retry is the wait, so the last error is rethrown without waiting for a retry
    // that won't come. A hand-written loop was rejected: it would repeat what `retry` does with
    // cancellation and its budget. A `RetryStrategy` of its own was rejected too: `retry(_:on:_:)`
    // already counts the retries and passes only this error to the wait.
    /// Responds to rate limiting by running this work again, up to `retries` times, each time
    /// after waiting as long as the server asks.
    ///
    /// A retry runs the whole of this work again, everything upstream of the operator, not just
    /// the request that was refused. Whether a method is idempotent is read from that refused
    /// request, which the error carries.
    ///
    /// It retries ``HTTPClientError/tooManyRequests`` (RFC 6585 §4) and
    /// ``HTTPServerError/serviceUnavailable``, which RFC 9110 §15.6.4 makes a temporary overload.
    /// Before each retry it waits on ``DependencyInjection/Container/RESTServiceClock``:
    ///
    /// - the response's `Retry-After` (RFC 9110 §10.2.3), waited exactly, as jitter could retry
    ///   sooner than the server asked. Delay-seconds counts from when the response arrived. An
    ///   HTTP-date counts from the response's `Date` field (``OriginationDate``) when it has one
    ///   that parses, so the server's clock measures its own date (as RFC 9111 §4.2.1 measures
    ///   `Expires`), and from when the response arrived when it has none. RFC 9110 §6.6.1 has an origin server with a
    ///   clock send `Date` in every 4xx response, a 429 included, and lets a 503 omit it; for a
    ///   response without one, it has the recipient record when the response was received.
    /// - without a `Retry-After` that reads, the response's ``RateLimit`` field
    ///   (draft-ietf-httpapi-ratelimit-headers-12 §3): the effective window of a policy with no
    ///   available quota, as §7 says "A client SHOULD NOT exceed the available quota within the
    ///   time expressed in the effective window parameter". With several such policies, the
    ///   longest window, as a request before it ends would exceed that policy's quota. A
    ///   `Retry-After` that reads wins over the field, as §7 has it: "If a response contains both
    ///   the RateLimit and Retry-After fields, the Retry-After field MUST take precedence and the
    ///   effective window MAY be ignored." A `RateLimit` field that doesn't parse is ignored, as
    ///   §7 requires, and so is one whose policies all have quota left or no window. So is the
    ///   field on a response that came from a cache, as §8.4 says it "SHOULD be ignored on
    ///   responses that come from cache" because its values may not be current: one with an `Age`
    ///   field (RFC 9111 §5.1) greater than 0, or with an `Age` that doesn't read, since §5.1 says
    ///   an `Age` field means the origin server didn't generate or validate the response for this
    ///   request.
    /// - the next backoff of the strategy `fallback` builds, when neither field gives a wait,
    ///   because a server that asks the client to slow down still asked, even if it didn't say
    ///   how long. When the strategy declines (its attempts are spent), the retries end.
    /// - nothing, the first time either field asks for no wait (`Retry-After: 0`, a date already
    ///   past, or an effective window of `0`). Later ones wait the strategy's backoff instead, as
    ///   an immediate retry more than once only adds load the server just refused.
    ///
    /// Only requests whose method RFC 9110 §9.2.2 calls idempotent are retried: GET, HEAD,
    /// OPTIONS, TRACE, PUT and DELETE. RFC 9110 says a client "SHOULD NOT automatically retry a
    /// request with a non-idempotent method", and neither status says the request wasn't applied.
    /// A POST or PATCH, or an extension method, throws its error unretried unless
    /// `retryingNonIdempotentMethods` is `true`, for a request the caller knows is safe to repeat
    /// (one carrying an idempotency key, say). A constant such as `HTTPClientError.tooManyRequests` carries no request, so only
    /// that opt-in retries it; a mock throws one made with
    /// ``HTTPClientError/init(request:response:data:url:)`` to be retried as a real answer is.
    ///
    /// Each retry runs this work again, so the request modifier builds a fresh request. Every
    /// other error, other error statuses included, passes through unchanged and isn't retried.
    /// Each retry logs an `info` record to ``DependencyInjection/Container/RESTServiceLogger``
    /// as it is sent, with the method, host, status and the wait.
    ///
    /// ```swift
    /// let output = try await client.get(url)
    ///     .respondToRateLimiting(fallback: {
    ///         ExponentialBackoffStrategy(initialDelay: .milliseconds(800), maxDelay: .seconds(60), jitter: .full())
    ///     })
    ///     .execute()
    /// ```
    ///
    /// Each execution starts afresh: `retries` retries, a strategy `fallback` builds for it, and
    /// the one immediate retry. So one `fallback` closure can be stored and handed to every
    /// request without one request spending another's backoff. `maximumWait` gives up on a long
    /// `Retry-After` and keeps the error; a `timeout` outside bounds the whole call, and throws
    /// `TimeoutError` instead.
    ///
    /// - Parameters:
    ///   - retries: How many times to run this work again; `0` never does. Defaults to `3`.
    ///   - fallback: Builds, once per execution, the strategy that says how long to wait when the
    ///     response has neither a `Retry-After` nor a `RateLimit` field the work can read a wait
    ///     from, or after the one immediate retry, such as an `ExponentialBackoffStrategy` with
    ///     jitter. It waits on ``DependencyInjection/Container/RESTServiceClock``.
    ///   - maximumWait: The longest wait a `Retry-After` or `RateLimit` field asks for to wait
    ///     out; a longer one ends the retries at once, without waiting. `nil`, the default, waits
    ///     as long as the server asks, up to 2^31 seconds (about 68 years), the bound
    ///     ``RetryAfter/delay(after:)`` puts on any wait, and the operator on an effective window.
    ///     RFC 9110 sets no bound, and the RateLimit fields draft (§9.5.1) has clients set their
    ///     own.
    ///   - retryingNonIdempotentMethods: Whether to retry a request whose method isn't idempotent.
    ///     Defaults to `false`.
    /// - Returns: Work that gives the first answer with no error status. It throws the last
    ///   ``HTTPClientError/tooManyRequests`` or ``HTTPServerError/serviceUnavailable``, with its
    ///   request, response and body, once `retries` are spent, the fallback strategy declines or
    ///   the wait the server asks for exceeds `maximumWait`; any other error this work throws, unchanged; and
    ///   `CancellationError` when it is cancelled during a wait or before an immediate retry,
    ///   sending no further request.
    public func respondToRateLimiting<Fallback: BackoffStrategy<AnyClock<Duration>>>(
        retries: UInt = 3,
        fallback: @escaping @Sendable () -> Fallback,
        maximumWait: Duration? = nil,
        retryingNonIdempotentMethods: Bool = false
    ) -> some AsynchronousUnitOfWork<Success> {
        let dependencies = OperatorDependencies()
        // The waits, and the retry that spends them, are built inside the work, so every execution
        // gets its own: an `ExponentialBackoffStrategy` is an actor whose count is never reset, and
        // `retry`'s budget lives in its instance. Taking a strategy value was rejected for that
        // reason: one held in a property would be spent across every request.
        return DeferredTask {
            Waits(clock: dependencies.clock, fallback: fallback(), maximumWait: maximumWait, immediateRetry: ImmediateRetry())
        }
        .flatMap { waits in
            self.mapError { error in
                // When the response arrived is a fact read here, as its error status arrives, not a
                // dependency: RFC 9110 §6.6.1 has a recipient record it for a response with no
                // `Date` field. Tests pin the wait through the response's `Date` field, which an
                // HTTP-date is measured from when it parses.
                guard let throttled = Throttled(error, receivedAt: Date()),
                      retryingNonIdempotentMethods || throttled.isIdempotent else { return error }
                return throttled
            }
            .retry(retries, on: Throttled.self) { throttled in
                DeferredTask {
                    let waited = try await waits.wait(for: throttled)
                    // Logged once the wait is over, as the retry is sent, so a wait that is
                    // cancelled or declined logs nothing. At info, as the retry is a recovery in
                    // progress, not a failure. Giving up logs nothing of its own: the client
                    // already logged the last 429 or 503 as a notice, and no retry record
                    // follows it.
                    dependencies.logger.info("Retrying a rate-limited request", metadata: throttled.logMetadata(waited: waited))
                }
            }
        }
        .mapError { ($0 as? Throttled)?.error ?? $0 }
    }
}

/// An error status to wait out before a retry, with the wait its `Retry-After` or `RateLimit`
/// field asks for, if either has one that reads.
private struct Throttled: Error {
    /// The 429 or 503 that was thrown, which the caller gets back once the retries end.
    let error: any HTTPError
    /// The method of the request it answers, as sent; `nil` for an error carrying no request.
    let requestMethod: HTTPRequest.Method?
    /// The wait the server asks for: its `Retry-After`, which takes precedence, else its
    /// `RateLimit`; `nil` when neither gives one.
    let serverWait: Duration?

    /// The error to wait out for `error`, or `nil` when it isn't a 429 or 503.
    ///
    /// - Parameter receivedAt: When the response arrived.
    init?(_ error: any Error, receivedAt: Date) {
        guard let answered = error as? any HTTPError,
              HTTPClientError.tooManyRequests ~= answered || HTTPServerError.serviceUnavailable ~= answered else { return nil }
        self.error = answered
        requestMethod = answered.request?.method
        // draft-ietf-httpapi-ratelimit-headers-12 §7: "the Retry-After field MUST take precedence".
        // A malformed Retry-After asks for no wait, so it counts as absent and the RateLimit field
        // or the fallback strategy decides.
        serverWait = answered.response.flatMap { (try? $0.retryAfterDelay(receivedAt: receivedAt)) ?? $0.rateLimitDelay }
    }

    /// Whether RFC 9110 §9.2.2 calls the request's method idempotent: PUT, DELETE, and the safe
    /// methods GET, HEAD, OPTIONS and TRACE (§9.2.1).
    var isIdempotent: Bool {
        requestMethod?.isIdempotent ?? false
    }
}

extension Throttled {
    // The method, host and status, as the client logs them, and never the path, query or fields;
    // `cause` tells a throttled retry from one for another reason. `wait` is how long was waited,
    // or `fallback` when the fallback strategy chose the wait, which it doesn't report.
    fileprivate func logMetadata(waited: Duration?) -> Logger.Metadata {
        [
            "method": "\(requestMethod?.rawValue ?? "")",
            "host": "\(error.request?.url?.host ?? "")",
            "status": "\(error.status.code)",
            "cause": "throttled",
            "wait": "\(waited.map { "\($0)" } ?? "fallback")",
        ]
    }
}

/// How the work waits before each retry.
private struct Waits<Fallback: BackoffStrategy<AnyClock<Duration>>>: Sendable {
    let clock: AnyClock<Duration>
    let fallback: Fallback
    let maximumWait: Duration?
    let immediateRetry: ImmediateRetry

    /// Waits out the server's wait, or the fallback's next backoff without one or after the
    /// immediate retry is spent.
    ///
    /// - Returns: How long it waited, `.zero` for the immediate retry, or `nil` when it waited the
    ///   fallback's backoff, whose length the strategy doesn't report.
    /// - Throws: `throttled` when the server's wait exceeds the maximum wait or the fallback
    ///   declines, which ends the retries with its error, and `CancellationError` when cancelled
    ///   during the wait, or before the immediate retry.
    func wait(for throttled: Throttled) async throws -> Duration? {
        if let serverWait = throttled.serverWait {
            if let maximumWait, serverWait > maximumWait { throw throttled }
            // A test clock suspends even a zero sleep until it is advanced, so none is started.
            guard serverWait <= .zero else {
                try await clock.sleep(for: serverWait)
                return serverWait
            }
            if await immediateRetry.claim() {
                // Nothing here suspends on a clock, so this is where a cancelled task stops before
                // the request is sent again.
                try Task.checkCancellation()
                return .zero
            }
        }
        // The unit turns a backoff's count into a duration; one made with durations ignores it.
        let seconds: ClockDurationUnit<AnyClock<Duration>, Int> = { .seconds($0) }
        guard try await fallback.backoff(clock: clock, durationUnit: seconds) else { throw throttled }
        return nil
    }
}

// An actor rather than a Mutex: it's claimed only before a retry, next to a sleep, so the hop
// costs nothing that matters; a Mutex would pay off only if it were claimed in a hot path.
/// Whether the one retry with no wait has been made.
private actor ImmediateRetry {
    private var isSpent = false

    /// Claims the immediate retry: `true` the first time, `false` after.
    func claim() -> Bool {
        defer { isSpent = true }
        return !isSpent
    }
}
