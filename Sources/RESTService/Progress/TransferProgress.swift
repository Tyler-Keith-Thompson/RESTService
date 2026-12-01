// A value rather than Foundation's `Progress`, which is a mutable class that isn't Sendable and
// reports through key-value observing, which Linux doesn't have. Its names are `Progress`'s, so a
// caller who already shows a `Progress` reads this one the same way; the units are bytes.
/// How much of a body has been transferred: the bytes so far, and the body's size when it is
/// known.
///
/// A request body's size is known when its `HTTPBody` has a known length, as a file's has; a
/// response body's when the response announced it in its `Content-Length` and the transport
/// delivers the bytes as they were sent.
public struct TransferProgress: Hashable, Sendable {
    /// The bytes transferred so far.
    public let completedUnitCount: Int64
    /// The body's size in bytes, or `nil` when it isn't known.
    public let totalUnitCount: Int64?

    /// Progress of `completedUnitCount` bytes, of `totalUnitCount` when it is known.
    ///
    /// - Parameters:
    ///   - completedUnitCount: The bytes transferred so far.
    ///   - totalUnitCount: The body's size in bytes, or `nil` when it isn't known.
    public init(completedUnitCount: Int64, totalUnitCount: Int64?) {
        self.completedUnitCount = completedUnitCount
        self.totalUnitCount = totalUnitCount
    }

    /// The fraction of the body transferred so far, from 0 to 1, or `nil` when its size isn't
    /// known.
    ///
    /// A body known to be empty is wholly transferred, so its fraction is 1.
    public var fractionCompleted: Double? {
        totalUnitCount.map { total in total == 0 ? 1 : Double(completedUnitCount) / Double(total) }
    }
}
