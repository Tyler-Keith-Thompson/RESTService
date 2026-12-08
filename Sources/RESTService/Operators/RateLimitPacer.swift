import Clocks
import DependencyInjection
import Foundation
import HTTPTypes

// An actor rather than a Mutex: it's touched twice per paced request, right before the transport
// call and once its response arrives, next to a sleep and a network round trip, so the hop costs
// nothing that matters. A Mutex would pay off only if it were reached in a hot path, and it can't
// be held across the sleep anyway.
//
// Public only so that a consumer's test can name its factory, `Container.RESTServiceRateLimitPacer`,
// to opt into it with `useProduction()`; everything it does is internal, reached through
// `pacingToRateLimit()`. A reference type, against the house rule for public types, because its
// whole job is state that every paced request to an origin shares.
//
// Keyed by origin, as RFC 6454 makes the origin the unit a server's resources share, and the
// quota a `RateLimit` field reports is the server's; then by policy, as each policy's window
// passes on its own (draft-ietf-httpapi-ratelimit-headers-12 §3.1).
/// The quota a rate-limited server reported spent, by origin and quota policy, which
/// ``Afluent/AsynchronousUnitOfWork/pacingToRateLimit()`` waits out before sending to that origin.
///
/// ``DependencyInjection/Container/RESTServiceRateLimitPacer`` makes the one every paced request in
/// a container shares. It has no API of its own.
public actor RateLimitPacer {
    /// The pacer of the `pacingToRateLimit()` work the current task is executing, if any, which the
    /// client waits on before it hands a request to its transport.
    // A task-local rather than a parameter, as `TransferProgressReporter.current` is: pacing is
    // wanted around work already built, with other operators applied, and only the client knows
    // the URL each request goes to. Afluent runs work in a `Task` that inherits task-locals.
    @TaskLocal static var current: RateLimitPacer?

    /// The clock the pacer reads the time from and waits on: ``DependencyInjection/Container/RESTServiceClock``.
    @ConstructorInjected(Container.RESTServiceClock) private var clock: AnyClock<Duration>

    /// For each origin, for each policy whose quota is spent, the instant until which it stays spent.
    private var spentUntil: [Origin: [QuotaPolicy.Identifier: AnyClock<Duration>.Instant]] = [:]

    /// A pacer with no quota recorded as spent.
    init() {}

    /// Waits until every quota policy recorded as spent for `origin` has its window over.
    ///
    /// Returns at once when none is, without starting a sleep.
    ///
    /// - Parameter origin: The origin the request goes to.
    /// - Throws: `CancellationError` when the task is cancelled during the wait.
    func wait(before origin: Origin) async throws {
        let now = clock.now
        // Windows already over are dropped here, so an origin's entries don't outlive its windows.
        let spent = (spentUntil[origin] ?? [:]).filter { $0.value > now }
        spentUntil[origin] = spent.isEmpty ? nil : spent
        // A test clock suspends even a zero sleep until it is advanced, so none is started.
        guard let deadline = spent.values.max() else { return }
        try await clock.sleep(until: deadline, tolerance: nil)
    }

    /// Records the quota `response` reports for `origin`: a policy with none available is spent for
    /// its effective window, and a policy with some available is no longer spent.
    ///
    /// A response without a `RateLimit` field, with one that is malformed, or that came from a cache
    /// changes nothing, as draft-ietf-httpapi-ratelimit-headers-12 §7 has a malformed field ignored
    /// and §8.4 one on a cached response. Nor does one with a `Retry-After` that reads, as §7 says
    /// "If a response contains both the RateLimit and Retry-After fields, the Retry-After field
    /// MUST take precedence and the effective window MAY be ignored." A policy with no quota and
    /// no window says nothing about how long to wait, so it changes nothing either.
    ///
    /// - Parameters:
    ///   - response: The response that arrived, whatever its status.
    ///   - origin: The origin the request went to.
    func record(_ response: HTTPResponse, from origin: Origin) {
        // When the response arrived only decides when an HTTP-date Retry-After is due; here only
        // whether it reads matters, so the time it is read at is as good as any.
        guard !response.isServedFromCache,
              (try? response.retryAfter(receivedAt: Date())) == nil,
              let rateLimit = try? response.rateLimit() else { return }
        let now = clock.now
        var spent = spentUntil[origin] ?? [:]
        for serviceLimit in rateLimit.serviceLimits {
            if let window = serviceLimit.spentWindow {
                spent[serviceLimit.policy] = now.advanced(by: window)
            } else if serviceLimit.availableQuota > 0 {
                spent[serviceLimit.policy] = nil
            }
        }
        spentUntil[origin] = spent.isEmpty ? nil : spent
    }
}
