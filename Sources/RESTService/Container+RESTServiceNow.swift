import DependencyInjection
import Foundation

// The wall clock is a factory of its own, beside `RESTServiceClock`, because a `Retry-After` date
// is a calendar date and a `Clock`'s instants are not. A response's `Date` field is preferred
// where it parses, but an RFC 850 date still needs the current date for its century, and a 5xx
// may carry no `Date` (RFC 9110 §6.6.1).
extension Container {
    /// The current date, which RESTService's operators read when a response arrives; `Date.now` by
    /// default.
    ///
    /// ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
    /// measures a `Retry-After` date from it when the response has no `Date` field that parses.
    /// Unlike ``RESTServiceClock``, which is fixed when the operator is applied, the date is read
    /// as each 429 or 503 arrives, from the container that was current when the operator was
    /// applied; no other answer reads it. Register a fixed date to make that wait known:
    ///
    /// ```swift
    /// Container.RESTServiceNow.register { Date(timeIntervalSince1970: 1_800_000_000) }
    /// ```
    ///
    /// A consumer's test whose request may be answered with a 429 or 503 under the operator, inside
    /// `withTestContainer`, must register this factory, or opt into the real date with
    /// `Container.RESTServiceNow.useProduction()`, as resolving an unregistered
    /// factory in a test container is a fatal error.
    public static let RESTServiceNow = Factory {
        Date.now
    }
}
