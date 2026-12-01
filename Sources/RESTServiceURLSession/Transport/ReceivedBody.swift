#if canImport(Darwin)
import Foundation
import OpenAPIRuntime

/// A streamed response's body as a ``StreamingDelegate`` receives it: its pieces in the order they
/// arrive, ending when the task does.
///
/// The task is cancelled when the body stops being read before its end: when the task reading it
/// is cancelled, or the body is released.
struct ReceivedBody: AsyncSequence, Sendable {
    typealias Element = HTTPBody.ByteChunk

    /// The delegate the body arrives through.
    private let delegate: StreamingDelegate
    /// The transfer, which ends when nothing holds the body any more.
    private let transfer: Transfer

    /// The body that arrives through `delegate` for `task`.
    init(delegate: StreamingDelegate, task: URLSessionTask) {
        self.delegate = delegate
        transfer = Transfer(task: task)
    }

    func makeAsyncIterator() -> Iterator {
        Iterator(chunks: delegate.chunks.makeAsyncIterator(), delegate: delegate, transfer: transfer)
    }

    /// Reads the body a chunk at a time.
    struct Iterator: AsyncIteratorProtocol {
        fileprivate var chunks: AsyncThrowingStream<HTTPBody.ByteChunk, any Error>.Iterator
        fileprivate let delegate: StreamingDelegate
        // Held so the transfer lasts while the body is being read, even once the sequence is gone.
        fileprivate let transfer: Transfer

        // A cancelled AsyncThrowingStream ends with `nil`, which would read as the body's end; a
        // body cut off by cancellation throws CancellationError instead.
        mutating func next() async throws -> Element? {
            do {
                guard let chunk = try await chunks.next() else {
                    try Task.checkCancellation()
                    return nil
                }
                return chunk
            } catch {
                throw delegate.failure(for: error)
            }
        }
    }
}

extension ReceivedBody {
    // A class for its deinit: the stream's own termination handler can't see the body released,
    // as the delegate holds the stream's other end until the task completes. Cancelling a task
    // that has completed does nothing, so a body read to its end is unaffected.
    /// Cancels the task once nothing holds the body.
    fileprivate final class Transfer: Sendable {
        let task: URLSessionTask

        init(task: URLSessionTask) {
            self.task = task
        }

        deinit {
            task.cancel()
        }
    }
}
#endif
