#if canImport(Darwin)
import Afluent
import Foundation
import OpenAPIRuntime

// URLSession reads a streamed request body from an InputStream. The stream is one end of a bound
// pair, the one way Foundation offers to turn bytes made elsewhere into a stream it reads;
// subclassing InputStream was rejected, as URLSession reads through CoreFoundation, which a Swift
// subclass only works with by overriding undocumented methods.
/// Writes a request body into a bound stream pair as the body is read, for URLSession to read from
/// the pair's other end.
enum RequestBodyPump {
    /// The size of the pair's buffer: how far writing may run ahead of URLSession's reading.
    private static let bufferSize = 64 * 1024

    /// Starts reading `body` into a new bound pair.
    ///
    /// The pump ends the stream when `body` ends. When `body` throws, it leaves the stream open,
    /// so URLSession never reads a cut-off body as a whole one, and calls `failing` with the
    /// error, which stops the task. Cancelling the pump closes the stream and stops it reading,
    /// even while it waits for URLSession to make room; so does URLSession closing its end.
    ///
    /// - Parameters:
    ///   - body: The request's body.
    ///   - failing: Called with the error `body` throws, if it throws one.
    /// - Returns: The stream URLSession reads, and the task writing into it.
    static func start(reading body: HTTPBody, failing: @escaping @Sendable (any Error) -> Void) -> (stream: InputStream?, pump: Task<Void, Never>) {
        var input: InputStream?
        var output: OutputStream?
        Stream.getBoundStreams(withBufferSize: bufferSize, inputStream: &input, outputStream: &output)
        // Foundation always makes both ends; without them there is no stream to give URLSession,
        // which fails the task when it gets none.
        guard let output else {
            return (nil, Task {})
        }
        let writer = BoundStreamWriter(output)
        let pump = Task {
            // Every way out closes the stream: the body's end, URLSession closing its end, and
            // the cancellation that stops a write or ends the hold after a failure.
            defer { writer.close() }
            do {
                for try await chunk in body {
                    guard await writer.write(chunk) else { return }
                }
            } catch {
                guard !Task.isCancelled else { return }
                failing(error)
                await writer.holdOpenUntilCancelled()
            }
        }
        return (input, pump)
    }
}

// @unchecked because OutputStream isn't Sendable: the stream, and the write waiting for room,
// are touched only on `queue`, a serial queue of its own, off the cooperative pool.
//
// The stream is scheduled on that queue and written only when it has room, so a write never
// blocks. A blocking write was rejected: it holds the queue until URLSession reads, so when
// URLSession abandons the stream without closing it while the buffer is full, nothing can reach
// the queue to close the stream, and the pump and a dispatch thread wait for ever.
/// Writes into one end of a bound stream pair as the reader makes room for the bytes.
private final class BoundStreamWriter: NSObject, StreamDelegate, @unchecked Sendable {
    private let output: OutputStream
    private let queue = DispatchQueue(label: "RESTServiceURLSession.RequestBodyPump")
    /// The bytes of the write in progress not yet written, and the write's continuation.
    private var pending: (bytes: ArraySlice<UInt8>, continuation: CheckedContinuation<Bool, Never>)?
    /// Whether the stream has been closed, or has ended or failed, so nothing more can be written.
    private var isDone = false

    init(_ output: OutputStream) {
        self.output = output
        super.init()
        queue.async {
            // The stream holds its delegate unretained. `finish()` removes it, and the pump
            // closes the writer on its every way out, while it still holds the writer.
            self.output.delegate = self
            CFWriteStreamSetDispatchQueue(self.output, self.queue)
            self.output.open()
        }
    }

    /// Writes all of `bytes`, waiting until the reader has made room for them.
    ///
    /// - Returns: Whether every byte was written; `false` once the reader has closed its end,
    ///   the stream failed, or the waiting task was cancelled, which closes the stream.
    func write(_ bytes: ArraySlice<UInt8>) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { self.begin(bytes, resuming: continuation) }
            }
        } onCancel: {
            close()
        }
    }

    // Releasing the stream closes it, which a reader takes for the body's end, so the stream is
    // held open until the task it was sent by has ended and cancelled the pump. Waits on a
    // subject nothing sends, which cancellation ends.
    /// Waits, holding the stream open, until the waiting task is cancelled.
    func holdOpenUntilCancelled() async {
        let cancelled = SingleValueSubject<Void>()
        _ = try? await cancelled.execute()
    }

    /// Ends the stream, so the reader sees the body's end, and ends a write in progress with
    /// `false`.
    func close() {
        queue.async { self.finish() }
    }

    func stream(_ stream: Stream, handle event: Stream.Event) {
        if event.contains(.errorOccurred) || event.contains(.endEncountered) {
            finish()
        } else if event.contains(.hasSpaceAvailable) {
            drain()
        }
    }
}

extension BoundStreamWriter {
    // On `queue`: starts a write, which a closed stream ends at once.
    fileprivate func begin(_ bytes: ArraySlice<UInt8>, resuming continuation: CheckedContinuation<Bool, Never>) {
        guard !isDone else { return continuation.resume(returning: false) }
        pending = (bytes, continuation)
        drain()
    }

    // On `queue`: writes as much of the pending bytes as there is room for, and resumes the write
    // once they are all written. With no room, the next `hasSpaceAvailable` event drains again.
    fileprivate func drain() {
        guard let write = pending else { return }
        var remaining = write.bytes
        while !remaining.isEmpty, output.hasSpaceAvailable {
            let written = remaining.withUnsafeBufferPointer { buffer in
                buffer.baseAddress.map { self.output.write($0, maxLength: buffer.count) } ?? 0
            }
            // Zero once the reader has closed its end, negative when the stream failed.
            guard written > 0 else { return finish() }
            remaining = remaining.dropFirst(written)
        }
        guard remaining.isEmpty else {
            pending = (remaining, write.continuation)
            return
        }
        pending = nil
        write.continuation.resume(returning: true)
    }

    // On `queue`: closes the stream, unscheduled first so no event arrives after, and ends the
    // write in progress, if there is one.
    fileprivate func finish() {
        guard !isDone else { return }
        isDone = true
        CFWriteStreamSetDispatchQueue(output, nil)
        output.delegate = nil
        output.close()
        pending?.continuation.resume(returning: false)
        pending = nil
    }
}
#endif
