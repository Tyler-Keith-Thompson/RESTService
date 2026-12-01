import OpenAPIRuntime

/// A body that reports, as each chunk is read, how many bytes have been read since its iterator
/// was made, and the body's length when it is known.
///
/// Each iterator counts from zero, so a body read again (a retry, or a transport sending it again)
/// reports its progress again from the start. An empty chunk reports nothing, so the counts a
/// reader sees only grow.
struct ProgressReportingBody: AsyncSequence, Sendable {
    typealias Element = HTTPBody.ByteChunk

    /// The body read.
    private let body: HTTPBody
    /// Which body it is.
    private let direction: TransferProgressReporter.Direction
    /// Where its progress goes.
    private let reporter: TransferProgressReporter

    /// `body`, the body going in `direction`, reporting to `reporter`.
    init(_ body: HTTPBody, _ direction: TransferProgressReporter.Direction, to reporter: TransferProgressReporter) {
        self.body = body
        self.direction = direction
        self.reporter = reporter
    }

    func makeAsyncIterator() -> Iterator {
        let total: Int64? = switch body.length {
        case .known(let length): length
        case .unknown: nil
        }
        return Iterator(chunks: body.makeAsyncIterator(), direction: direction, reporter: reporter, total: total)
    }

    /// Reads the body a chunk at a time, counting the bytes.
    struct Iterator: AsyncIteratorProtocol {
        fileprivate var chunks: HTTPBody.Iterator
        fileprivate let direction: TransferProgressReporter.Direction
        fileprivate let reporter: TransferProgressReporter
        fileprivate let total: Int64?
        fileprivate var completed: Int64 = 0

        mutating func next() async throws -> Element? {
            guard let chunk = try await chunks.next() else { return nil }
            if !chunk.isEmpty {
                completed += Int64(chunk.count)
                reporter.report(TransferProgress(completedUnitCount: completed, totalUnitCount: total), direction)
            }
            return chunk
        }
    }
}

extension HTTPBody {
    /// This body, reporting its progress in `direction` to `reporter` as it is read; unchanged when
    /// there is no reporter.
    func reportingProgress(_ direction: TransferProgressReporter.Direction, to reporter: TransferProgressReporter?) -> HTTPBody {
        guard let reporter else { return self }
        return HTTPBody(ProgressReportingBody(self, direction, to: reporter), length: length, iterationBehavior: iterationBehavior)
    }
}
