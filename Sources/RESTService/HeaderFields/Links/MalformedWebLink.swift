/// A `Link` value RFC 8288 §3 does not allow: a field value that breaks its grammar, or a
/// relation type that is neither a registered name nor a URI.
///
/// ``WebLinks/init(_:context:)`` and ``WebLink/RelationType/init(_:)`` throw it.
public struct MalformedWebLink: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
