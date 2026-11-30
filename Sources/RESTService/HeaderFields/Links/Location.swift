import Foundation
import HTTPTypes
internal import Parsing

/// The value of a `Location` header field (RFC 9110 §10.2.2): the resource a 201 (Created)
/// response created, or the one a 3xx (Redirection) response redirects to.
///
/// The field holds a URI-reference (RFC 3986 §4.1), which may be relative, so reading it takes
/// the URL to resolve it against: the URL the response came from, ``RESTServiceResponse/url``:
///
/// ```swift
/// let output = try await client.post(collection, body: payload).execute()
/// let created = try output.response.headerFields.value(Location.self, context: output.url)?.url
/// ```
///
/// After a redirect that is the URL the redirected request reached, not the one first asked for,
/// as RFC 3986 §5.1.3 makes the URI of the last request the base; without one it is the
/// request's target URL.
public struct Location: HTTPFieldValue {
    /// The URI-reference as the field wrote it, which ``fieldValue`` sends.
    public let reference: String
    /// The URL ``reference`` refers to, resolved against the base URL it was read with
    /// (RFC 3986 §5.2).
    public let url: URL
}

extension Location {
    /// Parses a `Location` field value, one URI-reference (RFC 9110 §10.2.2), and resolves it
    /// against `context`.
    ///
    /// The reference follows RFC 3986's grammar exactly: characters it doesn't allow, such as a
    /// space, a `"` or anything beyond ASCII, throw, as does a percent sign not followed by two
    /// hexadecimal digits. Spaces and tabs around the value are ignored. A relative reference
    /// resolves as RFC 3986 §5.2 says: `/a` replaces the base's path, `a` and `../a` resolve
    /// against its directory, `?q` keeps its path, `#f` keeps its path and query, `//host` keeps
    /// its scheme, and an empty reference is the base without its fragment. A reference with a
    /// scheme is its own URL. A reference with a scheme or a host keeps any `.` and `..` segments
    /// in its path as they were written, where RFC 3986 §5.2.2 would remove them.
    ///
    /// A reference that gives an `http` or `https` URL a userinfo, such as
    /// `https://bank.example@evil.example/`, throws: RFC 9110 §4.2.4 forbids a sender to generate
    /// one and has a recipient treat one as an error, as it is likely there to hide the host. A
    /// userinfo in `context` is the caller's, and a relative reference keeps it.
    ///
    /// The field takes a single reference, so a `Location` field on more than one line, which
    /// ``HTTPTypes/HTTPFields/value(_:context:)`` hands in joined with a comma and a space, throws:
    /// the joined text holds a space. RFC 9110 §10.2.2 notes that a comma can't separate a list
    /// here, as it is a character a URI-reference may hold.
    ///
    /// Resolution follows RFC 3986 alone, so a 3xx's reference without a fragment
    /// doesn't take the fragment of the URL it was read with. To redirect as RFC 9110 §10.2.2 has
    /// a user agent do, use ``redirectURL(inheritingFragmentOf:)``.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: The URL to resolve the reference against: the URL the response came from,
    ///     ``RESTServiceResponse/url``, which is the one a redirected request ended at
    ///     (RFC 3986 §5.1.3).
    /// - Throws: ``MalformedLocation`` when `fieldValue` is not one URI-reference, when it
    ///   resolves to a URL with no scheme, as a relative one does against a `context` without a
    ///   scheme, or when it gives an `http` or `https` URL a userinfo.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` and `context`.
    public init(_ fieldValue: String, context: URL) throws(MalformedLocation) {
        // Location = URI-reference, with OWS around a field value (RFC 9110 §5.5). A space or tab
        // inside the reference stops the reference, and the text after it fails the parse's end.
        let referenceParser = Parse(input: Substring.UTF8View.self) {
            OptionalWhitespace()
            Prefix { (byte: UInt8) in byte != 0x20 && byte != 0x09 }
            OptionalWhitespace()
        }
        guard let referenceBytes = try? referenceParser.parse(fieldValue) else { throw MalformedLocation() }
        let reference = String(decoding: referenceBytes, as: UTF8.self)
        guard let url = URL(uriReference: reference, resolvedAgainst: context) else { throw MalformedLocation() }
        self.init(reference: reference, url: url)
    }

    /// The URI-reference as it is sent, as it was written.
    ///
    /// - Complexity: O(1).
    public var fieldValue: String { reference }

    /// `Location`.
    public static var fieldName: HTTPField.Name { .location }

    /// The URL to redirect to: ``url``, given the fragment of `original` when it has none of its
    /// own, as RFC 9110 §10.2.2 has a user agent redirect a 3xx (Redirection) response.
    ///
    /// RFC 9110's example: a request for `http://www.example.org/index.html#larry` redirected to
    /// `http://www.example.net/index.html` goes to `http://www.example.net/index.html#larry`.
    ///
    /// - Parameter original: The URI reference the request's target was made from, fragment
    ///   included.
    /// - Returns: ``url`` when it has a fragment or `original` has none, and otherwise ``url``
    ///   with `original`'s fragment.
    /// - Complexity: O(*n*), where *n* is the length of ``url`` and `original`.
    public func redirectURL(inheritingFragmentOf original: URL) -> URL {
        guard url.fragment(percentEncoded: true) == nil,
              let fragment = original.fragment(percentEncoded: true),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url }
        components.percentEncodedFragment = fragment
        return components.url ?? url
    }
}
