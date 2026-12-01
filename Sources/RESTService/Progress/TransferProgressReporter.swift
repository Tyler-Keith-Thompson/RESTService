import Synchronization

// A task-local rather than a parameter: progress is wanted around work already built, with the
// package's operators (`retryTransportFailures`, `respondToRateLimiting`) and Afluent's applied, and
// those can't pass a parameter through to the transfer inside. Afluent runs work in a `Task` that
// inherits task-locals, as DependencyInjection's container is carried, so a transfer anywhere in
// the work finds the reporter of the `transferEvents()` sequence executing it. The client reads it
// once per execution, before it hands bodies to the transport, and the bodies carry it from there,
// so a transport that reads a body in a task of its own (URLSession's request body pump) still
// reports to it.
//
// Progress waiting to be read is coalesced, one value per direction, rather than queued: a slow
// reader would otherwise hold a value for every chunk of a large body. The newest value replaces an
// unread one, so the last value of each body, its whole size, is never lost.
//
// Package access, so RESTServiceURLSession's background session reports to it too: the system
// carries out its transfers, outside the process and through no body the client reads, so they
// report from the session's delegate.
/// Where the transfers of one execution of a unit of work report their progress, for the
/// ``Afluent/AsynchronousUnitOfWork/transferEvents()`` sequence running it to read.
package final class TransferProgressReporter: Sendable {
    /// The reporter of the `transferEvents()` sequence executing the current task's work, if any.
    @TaskLocal package static var current: TransferProgressReporter?

    /// Which body a progress value is for.
    package enum Direction: Sendable {
        /// The request's body.
        case upload
        /// The response's body.
        case download
    }

    /// Progress not yet read, at most one value per direction, in the order each was first
    /// reported; and whether the work has finished.
    private struct State {
        var unread: [(direction: Direction, progress: TransferProgress)] = []
        var isFinished = false
    }

    private let state = Mutex(State())
    /// Wakes the reader after each change; one wake-up stands for any number of changes.
    private let changed: AsyncStream<Void>.Continuation
    /// The wake-ups, read by the one sequence iterator that owns this reporter.
    let changes: AsyncStream<Void>

    /// A reporter with nothing reported.
    init() {
        (changes, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    /// Records `progress` of the body going in `direction`, replacing an unread value for it.
    package func report(_ progress: TransferProgress, _ direction: Direction) {
        state.withLock { state in
            if let index = state.unread.firstIndex(where: { $0.direction == direction }) {
                state.unread[index].progress = progress
            } else {
                state.unread.append((direction, progress))
            }
        }
        changed.yield()
    }

    /// Records that the work has finished, so nothing more will be reported.
    func finish() {
        state.withLock { $0.isFinished = true }
        changed.yield()
    }

    /// The oldest unread progress, taking it; or, when none is unread, whether the work has
    /// finished.
    func take() -> (unread: (direction: Direction, progress: TransferProgress)?, isFinished: Bool) {
        state.withLock { state in
            guard !state.unread.isEmpty else { return (nil, state.isFinished) }
            return (state.unread.removeFirst(), false)
        }
    }
}
