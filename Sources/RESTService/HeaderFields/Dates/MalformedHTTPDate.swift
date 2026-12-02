/// A field value that is not an HTTP-date in any of the three forms RFC 9110 §5.6.7 has a
/// recipient accept, or names an instant outside the years 0000 through 9999.
///
/// ``OriginationDate/init(_:context:)``, ``LastModified/init(_:context:)``,
/// ``Expires/init(_:context:)``, ``IfModifiedSince/init(_:context:)`` and
/// ``IfUnmodifiedSince/init(_:context:)`` throw it.
public struct MalformedHTTPDate: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
