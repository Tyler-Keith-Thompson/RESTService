/// An entity tag RFC 9110 §8.8.3 does not allow, or an `If-Match` or `If-None-Match` value
/// RFC 9110 §13.1.1 and §13.1.2 do not allow.
///
/// ``EntityTag/init(_:context:)``, ``EntityTag/init(opaqueTag:isWeak:)``,
/// ``IfMatch/init(_:context:)`` and ``IfNoneMatch/init(_:context:)`` throw it.
public struct MalformedEntityTag: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
