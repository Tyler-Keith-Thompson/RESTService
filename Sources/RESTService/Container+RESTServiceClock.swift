import Clocks
import DependencyInjection

// Named after the package rather than `clock`, as an application's own `Container.clock` (the
// owner's apps register one) would otherwise collide with it wherever both modules are imported.
extension Container {
    /// The clock RESTService's operators wait on, such as
    /// ``Afluent/AsynchronousUnitOfWork/respondToRateLimiting(retries:fallback:maximumWait:retryingNonIdempotentMethods:)``
    /// waiting out a `Retry-After`; a `ContinuousClock` by default.
    ///
    /// The operator resolves the clock once, when it is applied, so a wait runs on the clock
    /// registered then, in the container current then, however late the work runs. Register
    /// another to control the waits, such as a `TestClock` that a test advances:
    ///
    /// ```swift
    /// let clock = TestClock()
    /// Container.RESTServiceClock.register { AnyClock(clock) }
    /// ```
    ///
    /// A consumer's test that applies the operator inside `withTestContainer` must register this
    /// factory, or opt into the real clock with `Container.RESTServiceClock.useProduction()`, as
    /// resolving an unregistered factory in a test container is a fatal error.
    public static let RESTServiceClock = Factory {
        AnyClock(ContinuousClock())
    }
}
