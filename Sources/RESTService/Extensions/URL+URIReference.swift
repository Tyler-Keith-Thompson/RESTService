#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

extension URL {
    /// The URL a URI-reference (RFC 3986 §4.1) written in `text` refers to, resolved against
    /// `base` as RFC 3986 §5.2 says, or `nil` when `text` is not a URI-reference, the result has
    /// no scheme, `text` gives an `http` or `https` URL a userinfo (RFC 9110 §4.2.4), or the
    /// result is an `http` or `https` URL with an empty host (RFC 9110 §4.2.1, §4.2.2).
    ///
    /// `Location` and `Link` read their references with this, and the client resolves a request's
    /// URL with ``resolved(against:)``, so the two agree on what a reference means.
    ///
    /// - Parameters:
    ///   - text: The reference, with no whitespace around it.
    ///   - base: The base URI, which RFC 3986 §5.1.3 makes the URI the representation was
    ///     retrieved from: the last one a redirected request reached.
    /// - Complexity: O(*n*), where *n* is the length of `text` and `base`.
    init?(uriReference text: String, resolvedAgainst base: URL) {
        // An empty reference is the base itself without its fragment (RFC 3986 §5.2.2: the
        // base's path and query, the reference's undefined fragment). Foundation reads no URL from
        // empty text, so it is built here from the base's components.
        guard !text.isEmpty else {
            guard var components = URLComponents(url: base, resolvingAgainstBaseURL: true) else { return nil }
            components.fragment = nil
            guard let url = components.url, url.scheme != nil else { return nil }
            self = url
            return
        }
        guard let reference = URL(checking: text) else { return nil }
        let resolved = reference.resolved(against: base)
        guard let scheme = resolved.scheme?.lowercased() else { return nil }
        // RFC 9110 §4.2.4: a sender must not put a userinfo in an http or https reference, and a
        // recipient should treat one as an error, as it likely obscures the host for phishing
        // (`https://bank.example@evil.example/`). Only the reference's own counts: one the base
        // URL carries is the caller's.
        guard !(text.utf8.hasUserinfo && (scheme == "http" || scheme == "https")) else { return nil }
        // RFC 9110 §4.2.1 and §4.2.2: "A sender MUST NOT generate an "http" [or "https"] URI with
        // an empty host identifier. A recipient that processes such a URI reference MUST reject
        // it as invalid." Foundation reads `http:///a` and `https://` with no host.
        guard !((scheme == "http" || scheme == "https") && (resolved.host(percentEncoded: true) ?? "").isEmpty) else { return nil }
        self = resolved
    }

    /// The URL written in `text` when it is a URI (RFC 3986 §3), a URI-reference with a scheme,
    /// or `nil` when it is not.
    ///
    /// - Parameter text: The URI, with no whitespace around it.
    /// - Complexity: O(*n*), where *n* is the length of `text`.
    init?(uri text: String) {
        guard let url = URL(checking: text), url.scheme != nil else { return nil }
        self = url
    }

    /// The URL written in `text` when it is a non-empty URI-reference, unresolved.
    private init?(checking text: String) {
        // Foundation's parser checks each component's characters against RFC 3986's grammar when
        // asked not to percent-encode invalid ones, and two things more loosely, so those are
        // checked here. It reads a colon before the first `/`, `?` or `#` as ending a scheme only
        // when the scheme is valid, and otherwise as part of a path, which RFC 3986 §4.2 doesn't
        // allow in a relative reference's first segment (`:x`, `1a:b`). And it takes any
        // characters an IP-literal may hold between its brackets (`[;1::2]`), where §3.2.2 has an
        // IPv6 address or an IPvFuture.
        guard text.utf8.hasValidSchemeIfAny, text.utf8.hasValidIPLiteralIfAny,
              let url = URL(string: text, encodingInvalidCharacters: false) else { return nil }
        self = url
    }

    // A URL without a scheme is a relative reference, resolved against the base as RFC 3986 §5.2
    // says, which Foundation's `URL(string:relativeTo:)` implements. One that can't be resolved,
    // or has no base to resolve against, is returned as it is, and a caller that needs an
    // absolute URL checks the scheme.
    // The whole reference, `absoluteString`, so a URL made `relativeTo:` a relative URL of its
    // own keeps that part (`b` relative to `a/` resolves as `a/b`).
    //
    // Foundation removes dot segments only while merging a relative path: it keeps a reference
    // with a scheme as written, and a `//host` reference's path too. RFC 3986 §5.2.2 removes them
    // from every reference's path (`http://h/a/../b` is `http://h/b`), and §5.4.2 says parsers
    // "must remove the dot-segments", so every result with a scheme has its path put through
    // §5.2.4's remove_dot_segments. A result Foundation merged has none left, so that changes
    // nothing for it. Foundation's `standardized` was rejected: it is documented only as removing
    // them "if the URL conforms to RFC 1808", the obsoleted grammar, not as §5.2.4 does them.
    // Resolving the path as a reference against `scheme://authority/` was rejected too, since a
    // path that starts with `//` would read as an authority.
    func resolved(against base: URL?) -> URL {
        let resolved = if scheme == nil, let base, let merged = URL(string: absoluteString, relativeTo: base) {
            merged.absoluteURL
        } else {
            self
        }
        // The path is spliced into the URL's own text rather than set on URLComponents, whose
        // rebuilt URL would drop what normalization alone removes, such as an empty port
        // (`//h:/a`), which resolution keeps.
        let text = resolved.absoluteString
        guard resolved.scheme != nil, let components = URLComponents(string: text), components.string == text,
              let range = components.rangeOfPath else { return resolved }
        let path = text[range]
        var removed = String(path).removingDotSegments
        // Without an authority, a path starting with `//` would read back as one (`https:/.//h`
        // would become `https://h`), which RFC 3986 §3.3 rules out, so `/.` stays in front of
        // it, as the WHATWG URL standard does.
        if components.percentEncodedHost == nil, removed.hasPrefix("//") {
            removed = "/." + removed
        }
        guard removed != path else { return resolved }
        return URL(string: text.replacingCharacters(in: range, with: removed)) ?? resolved
    }
}

extension String {
    /// The path with its complete `.` and `..` segments removed, as RFC 3986 §5.2.4's
    /// remove_dot_segments does.
    ///
    /// - Complexity: O(*n*²) in the worst case, where *n* is the path's length; O(*n*) for paths
    ///   without dot segments.
    fileprivate var removingDotSegments: String {
        guard split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == "." || $0 == ".." }) else { return self }
        var input = Substring(self)
        var output = ""
        while !input.isEmpty {
            if input.hasPrefix("../") {
                input = input.dropFirst(3)
            } else if input.hasPrefix("./") {
                input = input.dropFirst(2)
            } else if input.hasPrefix("/./") {
                input = input.dropFirst(2)
            } else if input == "/." {
                input = "/"
            } else if input.hasPrefix("/../") {
                input = input.dropFirst(3)
                output.removeLastSegment()
            } else if input == "/.." {
                input = "/"
                output.removeLastSegment()
            } else if input == "." || input == ".." {
                input = ""
            } else {
                // The first segment, with its leading `/` if it has one, up to the next `/`.
                let start = input.hasPrefix("/") ? input.index(after: input.startIndex) : input.startIndex
                let end = input[start...].firstIndex(of: "/") ?? input.endIndex
                output += input[..<end]
                input = input[end...]
            }
        }
        return output
    }

    /// Removes the last `/` and everything after it, or everything when there is no `/`.
    private mutating func removeLastSegment() {
        removeSubrange((lastIndex(of: "/") ?? startIndex)...)
    }
}

extension String.UTF8View {
    /// Whether the text before its first `/`, `?` or `#` holds no colon, or holds one after a
    /// valid scheme: a letter, then letters, digits, `+`, `-` or `.` (RFC 3986 §3.1).
    fileprivate var hasValidSchemeIfAny: Bool {
        let end = firstIndex(where: \.startsPathQueryOrFragment) ?? endIndex
        guard let colon = self[..<end].firstIndex(of: .colon) else { return true }
        let scheme = self[..<colon]
        guard let first = scheme.first, first.isASCIILetter else { return false }
        return scheme.allSatisfy { $0.isASCIILetter || $0.isASCIIDigit || $0 == .plus || $0 == .hyphen || $0 == .period }
    }

    /// Whether the reference's authority, when it has one, holds no IP-literal, or one whose
    /// brackets hold an IPv6address or an IPvFuture (RFC 3986 §3.2.2).
    fileprivate var hasValidIPLiteralIfAny: Bool {
        guard let authority, let open = authority.firstIndex(of: .openingBracket) else { return true }
        let literal = authority[index(after: open)...].prefix { $0 != .closingBracket }
        return literal.isIPvFuture || literal.isIPv6Address
    }

    /// Whether the reference has an authority holding a userinfo and its `@` (RFC 3986 §3.2.1).
    var hasUserinfo: Bool {
        authority?.contains(.at) ?? false
    }

    /// The reference's authority, between the `//` and the next `/`, `?` or `#`, or `nil` when it
    /// has none (RFC 3986 Appendix B).
    private var authority: Substring.UTF8View? {
        let schemeEnd = firstIndex(where: \.startsPathQueryOrFragment) ?? endIndex
        let afterScheme = self[..<schemeEnd].firstIndex(of: .colon).map(index(after:)) ?? startIndex
        let rest = self[afterScheme...]
        guard rest.starts(with: [.slash, .slash]) else { return nil }
        return rest.dropFirst(2).prefix { !$0.startsPathQueryOrFragment }
    }
}

extension Substring.UTF8View {
    /// Whether the text is an IPvFuture: `v`, hexadecimal digits, `.`, then unreserved
    /// characters, sub-delims and colons (RFC 3986 §3.2.2).
    fileprivate var isIPvFuture: Bool {
        guard first == UInt8(ascii: "v") || first == UInt8(ascii: "V"), let dot = firstIndex(of: .period) else { return false }
        let version = self[index(after: startIndex) ..< dot]
        let rest = self[index(after: dot)...]
        return !version.isEmpty && version.allSatisfy(\.isHexadecimalDigit) && !rest.isEmpty && rest.allSatisfy(\.isFutureAddressCharacter)
    }

    /// Whether the text is an IPv6address (RFC 3986 §3.2.2), read with the platform's
    /// `inet_pton`, which takes the text forms of RFC 4291 §2.2 that RFC 3986's grammar spells
    /// out.
    fileprivate var isIPv6Address: Bool {
        var address = in6_addr()
        guard String(Substring(self)).withCString({ inet_pton(AF_INET6, $0, &address) }) == 1 else { return false }
        // Apple's `inet_pton` also takes a leading zero in a trailing IPv4 address's octet
        // (`::01.2.3.4`), which RFC 3986's dec-octet doesn't allow.
        let lastPiece = split(separator: .colon, omittingEmptySubsequences: false).last ?? []
        guard lastPiece.contains(.period) else { return true }
        return lastPiece.split(separator: .period).allSatisfy { $0.count == 1 || $0.first != UInt8(ascii: "0") }
    }
}

extension UInt8 {
    fileprivate static let plus = UInt8(ascii: "+")
    fileprivate static let hyphen = UInt8(ascii: "-")
    fileprivate static let period = UInt8(ascii: ".")
    fileprivate static let slash = UInt8(ascii: "/")
    fileprivate static let colon = UInt8(ascii: ":")
    fileprivate static let openingBracket = UInt8(ascii: "[")
    fileprivate static let closingBracket = UInt8(ascii: "]")
    fileprivate static let at = UInt8(ascii: "@")

    /// Whether the byte is `/`, `?` or `#`, which end a scheme's candidate and an authority.
    fileprivate var startsPathQueryOrFragment: Bool { self == .slash || self == UInt8(ascii: "?") || self == UInt8(ascii: "#") }

    fileprivate var isASCIILetter: Bool { (0x41 ... 0x5A).contains(self) || (0x61 ... 0x7A).contains(self) }

    fileprivate var isASCIIDigit: Bool { (0x30 ... 0x39).contains(self) }

    fileprivate var isHexadecimalDigit: Bool { isASCIIDigit || (0x41 ... 0x46).contains(self) || (0x61 ... 0x66).contains(self) }

    /// Whether the byte may follow an IPvFuture's `.`: an unreserved character, a sub-delim or a
    /// colon (RFC 3986 §3.2.2).
    fileprivate var isFutureAddressCharacter: Bool {
        isASCIILetter || isASCIIDigit || "-._~!$&'()*+,;=:".utf8.contains(self)
    }
}
