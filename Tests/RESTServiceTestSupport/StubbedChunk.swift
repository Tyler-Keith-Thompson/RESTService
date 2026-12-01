import Foundation

/// One piece of a streamed answer's body, delivered on its own once its gate opens.
public struct StubbedChunk: Sendable {
    /// The piece's bytes.
    public var data: Data
    /// The gate the piece waits at before it is delivered; `nil` delivers it right after the piece
    /// before it.
    public var gate: ResponseGate?

    /// A piece of the body holding `data`, delivered once `gate` opens.
    ///
    /// - Parameters:
    ///   - data: The piece's bytes.
    ///   - gate: The gate the piece waits at; none by default, so it follows the piece before it
    ///     at once.
    public init(_ data: Data, heldBy gate: ResponseGate? = nil) {
        self.data = data
        self.gate = gate
    }
}
