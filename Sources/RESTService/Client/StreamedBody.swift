import HTTPTypes
import OpenAPIRuntime

// Written here rather than composed from Afluent's sequence `mapError`, which restates each error
// but checks for cancellation only before it asks for a chunk. A transport's body built on an
// AsyncThrowingStream ends with `nil` when the task reading it is cancelled, which would read as
// the body's end, so a consumer cancelled partway would take a cut-off body for a whole one. This
// checks after the end too.
/// The body of a streamed response as the client hands it on: the transport's chunks unchanged,
/// a ``TransportFailure`` thrown as ``RESTServiceError/transportFailed(_:request:)`` with the
/// request it failed, and `CancellationError` when the body ends because the task reading it was
/// cancelled.
struct StreamedBody: AsyncSequence, Sendable {
    typealias Element = HTTPBody.ByteChunk

    /// The transport's body.
    private let body: HTTPBody
    /// The request the body answers.
    private let request: HTTPRequest

    /// The body `body`, answering `request`.
    init(_ body: HTTPBody, answering request: HTTPRequest) {
        self.body = body
        self.request = request
    }

    func makeAsyncIterator() -> Iterator {
        Iterator(chunks: body.makeAsyncIterator(), request: request)
    }

    /// Reads the transport's body a chunk at a time.
    struct Iterator: AsyncIteratorProtocol {
        fileprivate var chunks: HTTPBody.Iterator
        fileprivate let request: HTTPRequest

        mutating func next() async throws -> Element? {
            do {
                guard let chunk = try await chunks.next() else {
                    try Task.checkCancellation()
                    return nil
                }
                return chunk
            } catch let failure as TransportFailure {
                throw RESTServiceError.transportFailed(failure, request: request)
            }
        }
    }
}
