/// A `Location` value RFC 9110 §10.2.2 does not allow: a field value that is not one
/// URI-reference, one that doesn't resolve to a URL with a scheme against the base URL given, or
/// one that gives an `http` or `https` URL a userinfo, which RFC 9110 §4.2.4 makes an error.
///
/// ``Location/init(_:context:)`` throws it.
public struct MalformedLocation: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
