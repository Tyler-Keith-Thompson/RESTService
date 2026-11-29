/// A `Cache-Control` value RFC 9111 §5.2 does not allow: a field value that breaks its list
/// grammar, or an extension directive that can't be sent.
///
/// ``CacheControl/init(_:context:)`` and ``CacheControl/Extension/init(name:argument:)`` throw it.
public struct MalformedCacheControl: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
