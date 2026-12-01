import Afluent

extension AsynchronousUnitOfWork {
    // An operator on any unit of work rather than a second spelling of each request, so progress
    // is read from the same work a caller composes: with `retryTransportFailures`, a timeout or any
    // other operator applied first. Returning the work beside a progress stream, as Afluent's guide
    // suggests for a value that travels with work, was rejected: the stream would outlive every
    // execution, with no end to wait for, and lose what was sent before it was read. A progress
    // closure or delegate was rejected as the callbacks the package's API doesn't take.
    /// The progress of this work's transfers as it runs, then its output, as a sequence that
    /// executes the work when it is iterated.
    ///
    /// Each iteration executes the work once, and gives a ``TransferEvent`` for each change in how
    /// much of a body has been transferred: ``TransferEvent/uploadProgress(_:)`` as the transport
    /// reads the request's body to send it, and ``TransferEvent/downloadProgress(_:)`` as the
    /// response's body is read. Then it gives ``TransferEvent/completed(_:)`` with the work's
    /// output, and ends. When the work throws, so does the iteration, after the progress it
    /// reported.
    ///
    /// ```swift
    /// for try await event in client.download(url, to: destination).transferEvents() {
    ///     switch event {
    ///     case .uploadProgress: break
    ///     case .downloadProgress(let progress): show(progress.fractionCompleted)
    ///     case .completed(let download): finish(download)
    ///     }
    /// }
    /// ```
    ///
    /// Progress comes from the requests the work streams:
    /// ``RESTService/RESTService/streamRequest(_:method:body:requestModifier:consumingResponse:)``,
    /// ``RESTService/RESTService/upload(_:method:fromFile:requestModifier:)`` and
    /// ``RESTService/RESTService/download(_:method:to:requestModifier:)``. A buffered request
    /// reports none, so its iteration gives only its output. Each value counts the bytes of one
    /// body from its start, with the body's size when it is known, so the values for one body
    /// only grow, and its last is its whole size. A body with no bytes reports nothing. A retry
    /// sends the body again, so its progress starts again from zero.
    ///
    /// A reader slower than the transfer gets the newest value for each body, not every one in
    /// between, so a slow reader holds no backlog. Every value the work reported before it
    /// finished comes before ``TransferEvent/completed(_:)``.
    ///
    /// Stopping the iteration early, or cancelling the task iterating, cancels the work, which
    /// stops its transfers. Only cancelling the task waits: the iteration throws
    /// `CancellationError` once the work has stopped, and a download has removed what it wrote.
    /// Work that finished before the cancellation reached it gives
    /// ``TransferEvent/completed(_:)`` instead. Leaving the loop with `break`, or dropping the
    /// iterator, cancels the work without waiting for it, so the work may still be stopping, and a
    /// download's partial file still there, when the code after the loop runs. To know the work
    /// has stopped, iterate in a task, cancel that task and await it.
    ///
    /// The sequence holds this one unit of work, and every iteration executes it, so state the
    /// work keeps between executions carries over from one iteration to the next: a retry's
    /// budget and a backoff's count are spent across them, and work an earlier iteration
    /// cancelled stays cancelled, so iterating again throws `CancellationError`. To run the
    /// transfer again, build its work again and call `transferEvents()` on that. Work shared with
    /// `share()` reports to the iteration that executes it.
    ///
    /// - Returns: A sequence of the work's progress and then its output, which executes the work
    ///   each time it is iterated. Iterating it throws what the work throws, and
    ///   `CancellationError` when the iterating task is cancelled.
    public func transferEvents() -> TransferEventSequence<Success> {
        TransferEventSequence(self)
    }
}
