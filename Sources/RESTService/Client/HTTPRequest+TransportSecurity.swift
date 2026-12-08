#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import HTTPTypes

// Package access, so the client and RESTServiceURLSession's background session refuse the same
// requests. Both check the request the modifier returned, as the modifier may add the
// credentials or change the URL.
extension HTTPRequest {
    /// Throws when the request would send bearer credentials without transport security.
    ///
    /// RFC 6750 §5.3: "Clients MUST always use TLS [RFC5246] (https) or equivalent transport
    /// security when making requests with bearer tokens." A request whose `Authorization` or
    /// `Proxy-Authorization` carries the `Bearer` scheme, in any case, typed or set as text, may
    /// go to an `https` URL, to a Unix domain socket (`http+unix`), or to a loopback host
    /// (`localhost`, a name under `.localhost`, `127.0.0.0/8` or `::1`), none of which leaves the
    /// machine; to any other `http` URL it throws.
    ///
    /// - Throws: ``RESTServiceError/invalidRequest`` for bearer credentials to an `http` URL that
    ///   isn't a loopback host.
    /// - Complexity: O(*n*) in the size of the header fields.
    package func checkBearerTransportSecurity() throws(RESTServiceError) {
        guard scheme?.lowercased() == "http", headerFields.carriesBearerCredentials else { return }
        // A service mesh's plain-http hop to a sidecar may be "equivalent transport security",
        // but nothing in the URL says so, and the clause is a MUST, so only what the URL proves
        // is exempt. An opt-out on the configuration was rejected for that reason: a caller with
        // such a hop can send to the sidecar over https, or keep the token out of this client.
        guard authority?.isLoopbackHost == true else { throw .invalidRequest }
    }
}

extension HTTPFields {
    /// Whether an `Authorization` or `Proxy-Authorization` field holds credentials of the
    /// `Bearer` scheme, which compares case-insensitively (RFC 9110 §11.1).
    fileprivate var carriesBearerCredentials: Bool {
        contains { field in
            guard field.name == .authorization || field.name == .proxyAuthorization else { return false }
            // credentials = auth-scheme [ 1*SP ( token68 / #auth-param ) ] (RFC 9110 §11.4); the
            // scheme runs to the first space. Leading whitespace is skipped, as a lenient
            // recipient might.
            let value = field.value.drop { $0 == " " || $0 == "\t" }
            let scheme = value.prefix { $0 != " " && $0 != "\t" }
            return scheme.lowercased() == "bearer"
        }
    }
}

extension String {
    /// Whether the authority's host is a loopback host: `localhost` or a name under `.localhost`
    /// (RFC 6761 §6.3), an IPv4 address in `127.0.0.0/8`, or the IPv6 address `::1` (RFC 4291
    /// §2.5.3).
    fileprivate var isLoopbackHost: Bool {
        // authority = [ userinfo "@" ] host [ ":" port ] (RFC 3986 §3.2).
        let afterUserinfo = lastIndex(of: "@").map { self[index(after: $0)...] } ?? self[...]
        if afterUserinfo.hasPrefix("["), let close = afterUserinfo.firstIndex(of: "]") {
            var address = in6_addr()
            let literal = String(afterUserinfo[afterUserinfo.index(after: afterUserinfo.startIndex) ..< close])
            var loopback = in6_addr()
            guard inet_pton(AF_INET6, literal, &address) == 1, inet_pton(AF_INET6, "::1", &loopback) == 1 else { return false }
            return withUnsafeBytes(of: address) { lhs in withUnsafeBytes(of: loopback) { rhs in lhs.elementsEqual(rhs) } }
        }
        let host = (afterUserinfo.firstIndex(of: ":").map { afterUserinfo[..<$0] } ?? afterUserinfo).lowercased()
        // A trailing dot names the same host (RFC 1034 §3.1).
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        if name == "localhost" || name.hasSuffix(".localhost") { return true }
        var address = in_addr()
        guard inet_pton(AF_INET, name, &address) == 1 else { return false }
        // `s_addr` is in network byte order, so its first byte in memory is the first octet.
        return withUnsafeBytes(of: address) { $0.first == 127 }
    }
}
