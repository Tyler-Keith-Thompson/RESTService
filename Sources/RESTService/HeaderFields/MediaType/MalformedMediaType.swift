/// A media type RFC 9110 §8.3.1 does not allow: a field value that doesn't follow its grammar, or
/// a type, subtype or parameter that can't be sent; or an `Accept-Patch` list of media types
/// (RFC 5789 §3.1) that is malformed or empty.
///
/// ``MediaType/init(_:context:)``, ``MediaType/init(type:subtype:parameters:)``,
/// ``MediaType/Parameter/init(name:value:)``, ``AcceptPatch/init(_:context:)`` and
/// ``AcceptPatch/init(_:)`` throw it.
public struct MalformedMediaType: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
