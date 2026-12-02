/// An `Age` field value whose first member is not delta-seconds, the non-negative integer
/// RFC 9111 §5.1 allows, or that has no member at all.
///
/// ``Age/init(_:context:)`` throws it. RFC 9111 §5.1 has a cache that receives one ignore the
/// field, so a caller can treat the error as an absent `Age`.
public struct MalformedAge: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
