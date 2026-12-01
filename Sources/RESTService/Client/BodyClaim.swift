import OpenAPIRuntime
import Synchronization

// An Atomic rather than a Mutex or an actor: the claim is one flag read and set in one step, from
// whichever task reads the body, and an actor would add a hop to the first read of every body.
//
// The body is claimed when a transport first reads it, not when an execution starts: an
// execution that fails before its transport reads the body (a `notSent` failure, a refusal) has
// sent none of it, so a retry can still send it whole. Claiming when the transport makes its
// iterator was rejected for the same reason: HTTPBody marks a single-pass body as spent as soon
// as an iterator is made, so the caller's body is asked for its iterator only at the first read.
/// The caller's request body for a streamed request, handed to a transport once per execution, so
/// a body that can be read only once is read by one execution only, however many times its work is
/// executed.
final class BodyClaim: Sendable {
    /// The caller's body.
    private let body: HTTPBody
    /// Whether a transport has started reading the body.
    private let isClaimed = Atomic(false)

    /// The claim on `body`, which no transport has read yet.
    init(_ body: HTTPBody) {
        self.body = body
    }

    /// The body to hand a transport for one execution.
    ///
    /// A body that can be read again is the caller's, unchanged. A single-pass one is a body of
    /// the same length whose first read claims the caller's: when an earlier execution's transport
    /// has already read it, that read throws ``RESTServiceError/invalidRequest``, which a
    /// transport hands on unchanged, as it does any error its request body throws.
    func bodyToSend() -> HTTPBody {
        guard body.iterationBehavior == .single else { return body }
        return HTTPBody(ClaimingBody(claim: self), length: body.length, iterationBehavior: .single)
    }

    /// The caller's body, claimed for the read that asks.
    ///
    /// - Throws: ``RESTServiceError/invalidRequest`` when an earlier read claimed it, so there is
    ///   nothing left to send.
    fileprivate func claim() throws(RESTServiceError) -> HTTPBody {
        guard !isClaimed.exchange(true, ordering: .relaxed) else { throw .invalidRequest }
        return body
    }
}

/// A single-pass body that claims the caller's at its first read, and reads that.
private struct ClaimingBody: AsyncSequence, Sendable {
    typealias Element = HTTPBody.ByteChunk

    /// The claim on the caller's body.
    let claim: BodyClaim

    func makeAsyncIterator() -> Iterator {
        Iterator(claim: claim)
    }

    /// Claims the caller's body at the first read, then reads it a chunk at a time.
    struct Iterator: AsyncIteratorProtocol {
        let claim: BodyClaim
        /// The caller's body's iterator, once the first read has claimed it.
        var chunks: HTTPBody.Iterator?

        init(claim: BodyClaim) {
            self.claim = claim
        }

        mutating func next() async throws -> Element? {
            if chunks == nil {
                chunks = try claim.claim().makeAsyncIterator()
            }
            return try await chunks?.next()
        }
    }
}
