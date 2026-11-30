import Afluent
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Synchronization

extension URLSession {
    /// A unit of work that loads `request` in a data task whose delegate is `taskDelegate`, leaving
    /// the session's own delegate in place.
    ///
    /// Each execution makes a new task. Cancelling the work cancels its task, which fails with
    /// `URLError(.cancelled)`.
    ///
    /// - Parameters:
    ///   - request: The request to load.
    ///   - taskDelegate: The task's delegate.
    /// - Returns: The body and response, or the `URLError` the task failed with.
    func deferredDataTask(
        for request: URLRequest,
        taskDelegate: some URLSessionTaskDelegate & Sendable
    ) -> some AsynchronousUnitOfWork<(data: Data, response: URLResponse)> {
        DeferredTask { try await self.data(for: request, taskDelegate: taskDelegate) }
    }

    // `data(for:delegate:)` was rejected: swift-corelibs-foundation 6.4.3 keeps that delegate in
    // its task registry (URLSession.swift:735-746) but asks `task.delegate`, which it doesn't set,
    // about redirects (HTTPURLProtocol.swift:474-490), so on Linux the delegate never hears of
    // one. A completion-handler task whose `delegate` is set before `resume()` is asked on both
    // platforms. Afluent's `deferredDataTask(for:)` takes no delegate.
    private func data(for request: URLRequest, taskDelegate: some URLSessionTaskDelegate & Sendable) async throws -> (data: Data, response: URLResponse) {
        // The task, once made, and whether the work was cancelled before it was: behind a Mutex,
        // as the cancellation handler runs synchronously, on any thread.
        let state = Mutex<(task: URLSessionDataTask?, cancelled: Bool)>((nil, false))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = dataTask(with: request) { data, response, error in
                    switch (data, response, error) {
                    case (_, _, let error?): continuation.resume(throwing: error)
                    case (let data, let response?, nil): continuation.resume(returning: (data ?? Data(), response))
                    // URLSession calls back with a response or an error; this covers neither.
                    case (_, nil, nil): continuation.resume(throwing: URLError(.badServerResponse))
                    }
                }
                task.delegate = taskDelegate
                let cancelled = state.withLock { state in
                    state.task = task
                    return state.cancelled
                }
                task.resume()
                if cancelled { task.cancel() }
            }
        } onCancel: {
            state.withLock { state in
                state.cancelled = true
                return state.task
            }?.cancel()
        }
    }
}
