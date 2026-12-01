import Afluent

// A type of its own, generic over the output alone, rather than an opaque sequence or one generic
// over the work: the client's methods return `any AsynchronousUnitOfWork<Output>`, and an opaque
// or Self-generic result called on that existential comes back as an existential sequence, on
// which `map` and every other operator can't be called. Named as the standard library names its
// sequences (`AsyncMapSequence`).
/// A sequence that executes a unit of work each time it is iterated, giving the progress the
/// work's transfers report as it runs, then its output.
///
/// ``Afluent/AsynchronousUnitOfWork/transferEvents()`` makes one.
public struct TransferEventSequence<Output: Sendable>: AsyncSequence, Sendable {
    public typealias Element = TransferEvent<Output>
    public typealias Failure = any Error

    /// The work each iteration executes.
    private let work: any AsynchronousUnitOfWork<Output>

    /// The events of `work`, executed by each iteration.
    init(_ work: any AsynchronousUnitOfWork<Output>) {
        self.work = work
    }

    public func makeAsyncIterator() -> Iterator {
        Iterator(work: work)
    }

    /// Starts the work at the first `next()`, then gives each progress value the work reports,
    /// and its output once it has finished.
    public struct Iterator: AsyncIteratorProtocol {
        private let work: any AsynchronousUnitOfWork<Output>
        /// The execution, once started.
        private var execution: Execution?
        /// The reporter's wake-ups, read only here.
        private var changes: AsyncStream<Void>.Iterator?
        /// Whether the output or an error has been given, so the sequence has ended.
        private var hasEnded = false

        fileprivate init(work: any AsynchronousUnitOfWork<Output>) {
            self.work = work
        }

        /// The next progress value, or the work's output once every value it reported has been
        /// given; `nil` after that.
        ///
        /// - Throws: What the work throws, and `CancellationError` when the iterating task is
        ///   cancelled, which cancels the work and waits for it to stop. Work that had already
        ///   finished by then gives its output rather than throwing.
        public mutating func next() async throws -> TransferEvent<Output>? {
            guard !hasEnded else { return nil }
            let execution = self.execution ?? Execution(work)
            self.execution = execution
            var changes = self.changes ?? execution.reporter.changes.makeAsyncIterator()
            defer { self.changes = changes }
            while true {
                let (unread, isFinished) = execution.reporter.take()
                if let unread {
                    return switch unread.direction {
                    case .upload: .uploadProgress(unread.progress)
                    case .download: .downloadProgress(unread.progress)
                    }
                }
                if isFinished {
                    hasEnded = true
                    return .completed(try await execution.task.value)
                }
                // A wake-up stream ends only when the task reading it is cancelled, as nothing
                // finishes it; the work is cancelled then too, and awaited, so it has stopped
                // (a download has removed its partial file) by the time the iteration throws.
                // Work that finished before the cancellation reached it gives its output: its
                // effects have happened (a download's file is in place), and throwing over them
                // would report them as not having happened.
                guard await changes.next() != nil else {
                    hasEnded = true
                    execution.task.cancel()
                    if case .success(let output) = await execution.task.result {
                        return .completed(output)
                    }
                    throw CancellationError()
                }
            }
        }
    }
}

extension TransferEventSequence {
    // A class for its deinit: an iterator dropped before the work finished (a loop that breaks
    // out early) cancels the work rather than leaving it running unobserved. A deinit can't await,
    // so the work stops on its own time after that, unlike a cancelled `next()`, which waits.
    //
    // An unstructured Task rather than a child task: the work runs while the reader is suspended
    // between elements, and a child task would end with the `next()` that started it. It inherits
    // the reader's task-locals, so the work resolves from the reader's container.
    /// One execution of the work, with the reporter its transfers report to.
    fileprivate final class Execution: Sendable {
        let reporter: TransferProgressReporter
        let task: Task<Output, any Error>

        init(_ work: any AsynchronousUnitOfWork<Output>) {
            let reporter = TransferProgressReporter()
            self.reporter = reporter
            task = Task {
                defer { reporter.finish() }
                return try await TransferProgressReporter.$current.withValue(reporter) {
                    try await work.execute()
                }
            }
        }

        deinit {
            task.cancel()
        }
    }
}
