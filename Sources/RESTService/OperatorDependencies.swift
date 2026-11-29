import Clocks
import DependencyInjection
import Foundation
import Logging

// One value every opt-in HTTP operator (responding to rate limiting, and the retrying, refreshing,
// paginating and polling ones to follow) builds from, so each resolves its time dependencies the
// same way rather than each operator resolving them on its own.
/// What RESTService's operators on a unit of work depend on, resolved in the container current
/// when the operator is applied.
struct OperatorDependencies: Sendable {
    /// The clock the operator waits on: ``DependencyInjection/Container/RESTServiceClock``.
    let clock: AnyClock<Duration>
    /// The logger the operator logs to: ``DependencyInjection/Container/RESTServiceLogger``.
    // Injected rather than a `private static let logger`, as the client's is: see
    // `Container.RESTService`.
    let logger: Logger
    /// The container the operator was applied in, which ``now()`` resolves from later.
    private let container: Container

    /// The dependencies resolved in the current container.
    ///
    /// Called as the operator builds its work, not when the work runs, which may be in another
    /// context than the caller's.
    init() {
        clock = Container.RESTServiceClock()
        logger = Container.RESTServiceLogger()
        container = Container.current
    }

    /// The current date, from ``DependencyInjection/Container/RESTServiceNow``, read when it is
    /// called, such as when a response arrives.
    func now() -> Date {
        withContainer(container) { Container.RESTServiceNow() }
    }
}
