/// Thrown when text isn't an IP address of the form RFC 3986 §3.2.2 gives a URI's host:
/// `IPv4Address` or `IPv6Address`.
package struct MalformedIPAddress: Error, Hashable, Sendable {
    package init() {}
}
