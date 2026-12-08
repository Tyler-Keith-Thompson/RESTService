import Afluent
import DependencyInjection

// On any unit of work, as the other operators are, so it paces every request the work sends: a
// single request, a page chain, or a generated OpenAPI client's call (RESTServiceOpenAPI).
extension AsynchronousUnitOfWork {
    // The work runs with the pacer bound in a task-local that the client reads, since only the
    // client knows the origin each request goes to; a parameter couldn't reach it through the
    // operators already applied. The upstream is run with `execute()`, which starts a `Task` that
    // inherits the task-local, as `transferEvents()` runs its work, because Afluent offers no
    // other public way to run an upstream inside a scope. So, as with Afluent's `timeout`,
    // cancelling this work cancels the upstream instance for good, and work built afresh per call
    // (as every request is) is what to retry.
    /// Paces the requests this work sends so that none exceeds a quota a server reported spent:
    /// each request waits until the effective window of every quota policy its origin reported out
    /// of quota has passed.
    ///
    /// draft-ietf-httpapi-ratelimit-headers-12 §7 says "A client SHOULD NOT exceed the available
    /// quota within the time expressed in the effective window parameter." So after a response
    /// whose `RateLimit` field reports a policy with no available quota, `"default";a=0;w=30`,
    /// the next paced request to the same origin waits 30 seconds on
    /// ``DependencyInjection/Container/RESTServiceClock`` before it is sent. With several
    /// policies out of quota it waits for the longest window, as a request before it ends would
    /// exceed that policy's quota. A later response reporting quota left under a policy ends that
    /// policy's wait.
    ///
    /// ```swift
    /// let users = try await client.get(url)
    ///     .pacingToRateLimit()
    ///     .execute()
    /// ```
    ///
    /// Pacing is opt-in: only requests sent by work this operator is applied to wait, and only
    /// responses to them are recorded. What's recorded is kept by origin (scheme, host and port,
    /// RFC 6454) and by quota policy, in ``DependencyInjection/Container/RESTServiceRateLimitPacer``,
    /// which is cached, so every paced request in a container shares it. A request to another
    /// origin isn't held back. A transfer in RESTServiceURLSession's
    /// `RESTServiceBackgroundSession` isn't paced, as the system sends it.
    ///
    /// Every response is read, error statuses included, as a 429 or 503 carries the field too.
    /// A response without the field, or whose policies all have quota left or no window, asks for
    /// no wait. A malformed field is ignored, as §7 requires, and so is the field on a response
    /// that came from a cache, as §8.4 says it "SHOULD be ignored on responses that come from
    /// cache": one with an `Age` field greater than 0, or one that doesn't read. A response with a
    /// `Retry-After` that reads isn't paced by its `RateLimit` field, as §7 says "the Retry-After
    /// field MUST take precedence and the effective window MAY be ignored".
    ///
    /// It composes with
    /// ``respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``,
    /// which waits before retrying a refused request, while this waits before sending one at all.
    /// Applied outside it, a retry is paced too.
    ///
    /// - Returns: Work that gives this work's output, sending each of its requests once the
    ///   windows of its origin's spent quotas are over. It throws what this work throws, and
    ///   `CancellationError` when it is cancelled during a wait, sending nothing.
    public func pacingToRateLimit() -> some AsynchronousUnitOfWork<Success> {
        // Resolved when the operator is applied, as the other operators' dependencies are, so the
        // work paces with the record in the container current then, however late it runs.
        let pacer = Container.RESTServiceRateLimitPacer()
        return DeferredTask {
            try await RateLimitPacer.$current.withValue(pacer) {
                try await self.execute()
            }
        }
    }
}
