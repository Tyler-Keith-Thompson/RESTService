/// An `Allow` value RFC 9110 §10.2.1 does not allow: a list element that is not a method token,
/// or two methods with no comma between them.
///
/// ``Allow/init(_:context:)`` throws it.
public struct MalformedAllow: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
