/// A message context value RFC 9110 §10 does not allow: a `User-Agent`, `Server`, `From` or
/// `Referer` field value that doesn't follow its grammar, or a product, comment, address or display
/// name that can't be sent.
///
/// ``Product/init(name:version:)``, ``UserAgent/init(_:_:)``, ``Server/init(_:_:)``,
/// ``From/init(address:displayName:)``, and the `init(_:context:)` of ``UserAgent``, ``Server``,
/// ``From`` and ``Referer`` throw it.
public struct MalformedContextField: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
