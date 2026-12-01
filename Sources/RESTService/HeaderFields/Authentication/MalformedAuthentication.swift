/// An authentication field value or part RFC 9110 §11 does not allow: a value of `Authorization`,
/// `Proxy-Authorization`, `WWW-Authenticate`, `Proxy-Authenticate`, `Authentication-Info` or
/// `Proxy-Authentication-Info` that doesn't follow its grammar, or a scheme, token68, parameter
/// or Basic user-pass that can't be sent.
///
/// ``Authorization``, ``ProxyAuthorization``, ``WWWAuthenticate``, ``ProxyAuthenticate``,
/// ``AuthenticationInfo``, ``ProxyAuthenticationInfo``, ``Credentials``, ``Challenge`` and
/// ``AuthenticationParameter`` throw it.
public struct MalformedAuthentication: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
