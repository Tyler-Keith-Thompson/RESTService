import DependencyInjection

// Cached, so every paced request in a container shares what earlier responses reported: a
// unique pacer per request would forget the spent quota as soon as the response that reported it
// was read. Named after the package, as `RESTServiceClock` is, so it can't collide with an
// application's own factory.
extension Container {
    /// The quota a rate-limited server reported spent, which
    /// ``Afluent/AsynchronousUnitOfWork/pacingToRateLimit()`` records from each response and waits
    /// out before the next request to the same origin.
    ///
    /// Cached, so every paced request resolved in a container shares one record, and a request to
    /// an origin waits for what any earlier paced response from that origin reported. The pacer
    /// resolves ``RESTServiceClock`` when it is made, the first time this factory resolves in the
    /// container, and reads the time and waits on that clock from then on.
    ///
    /// A consumer's test that applies the operator inside `withTestContainer` must opt into the
    /// pacer with `Container.RESTServiceRateLimitPacer.useProduction()`, as resolving an
    /// unregistered factory in a test container is a fatal error. Each test container makes a
    /// pacer of its own, so one test's spent quota never holds back another's requests.
    public static let RESTServiceRateLimitPacer = Factory(scope: .cached) {
        RateLimitPacer()
    }
}
