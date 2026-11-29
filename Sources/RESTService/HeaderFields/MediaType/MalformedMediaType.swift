/// A media type RFC 9110 §8.3.1 does not allow: a field value that doesn't follow its grammar, or
/// a type, subtype or parameter that can't be sent.
///
/// ``MediaType/init(_:context:)``, ``MediaType/init(type:subtype:parameters:)`` and
/// ``MediaType/Parameter/init(name:value:)`` throw it.
public struct MalformedMediaType: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
