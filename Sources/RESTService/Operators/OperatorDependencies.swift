import Clocks
import DependencyInjection
import Logging

// One value every opt-in HTTP operator (responding to rate limiting, and the retrying, refreshing,
// paginating and polling ones to follow) builds from, so each resolves its time dependencies the
// same way rather than each operator resolving them on its own.
/// What RESTService's operators on a unit of work depend on, resolved in the container current
/// when the operator is applied.
///
/// Made as the operator builds its work, not when the work runs, which may be in another context
/// than the caller's.
struct OperatorDependencies: Sendable {
    /// The clock the operator waits on: ``DependencyInjection/Container/RESTServiceClock``.
    @ConstructorInjected(Container.RESTServiceClock) var clock: AnyClock<Duration>
    /// The logger the operator logs to: ``DependencyInjection/Container/RESTServiceLogger``.
    // Injected rather than a `private static let logger`, as the client's is: see
    // `Container.RESTService`.
    @ConstructorInjected(Container.RESTServiceLogger) var logger: Logger
}
