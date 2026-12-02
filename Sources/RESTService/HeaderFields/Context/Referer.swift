import Foundation
import HTTPTypes
internal import Parsing

/// The value of a `Referer` header field (RFC 9110 §10.1.3): the resource from which a request's
/// target URI was obtained.
///
/// RFC 9110 §10.1.3 defines it:
///
/// > `Referer = absolute-URI / partial-URI`
/// >
/// > The field value is either an absolute-URI or a partial-URI. In the latter case (Section 4),
/// > the referenced URI is relative to the target URI ([URI], Section 5).
///
/// A partial-URI may be relative, so reading or building a value takes the URL to resolve it
/// against: the request's target URI.
///
/// ```swift
/// let target = #URL("https://www.example.org/hypertext/Welcome.html")
/// let referer = try Referer("http://www.example.org/hypertext/Overview.html", context: target)
/// request.headerFields.setValue(referer)
/// ```
///
/// The client sends no `Referer` of its own; a request carries one only when its configuration
/// or request modifier sets it. When the target URI came from no resource with a URI of its own,
/// such as a URL a person typed, RFC 9110 §10.1.3 has a user agent send no `Referer` or
/// `about:blank`, which reads as its own URL.
public struct Referer: HTTPFieldValue {
    /// The absolute-URI or partial-URI as the field wrote it, which ``fieldValue`` sends.
    public let reference: String
    /// The URL ``reference`` refers to, resolved against the base URL it was read with
    /// (RFC 3986 §5.2).
    public let url: URL
}

extension Referer {
    /// Parses a `Referer` field value, an absolute-URI or a partial-URI (RFC 9110 §10.1.3), and
    /// resolves it against `context`.
    ///
    /// The value is read as a ``ContentLocation`` value is. The two forms together are a
    /// URI-reference (RFC 3986 §4.1) with no fragment, as RFC 9110 §4.1 defines partial-URI for
    /// elements "that can contain a relative URI but not a fragment component", so a `#` throws.
    /// Otherwise the reference follows RFC 3986's grammar exactly: characters it doesn't allow,
    /// such as a space, a `"` or anything beyond ASCII, throw, as does a percent sign not
    /// followed by two hexadecimal digits. Spaces and tabs around the value are ignored. A
    /// relative reference resolves as RFC 3986 §5.2 says: `/a` replaces the base's path, `a` and
    /// `../a` resolve against its directory, `?q` keeps its path, `//host` keeps its scheme, and
    /// an empty reference is the base without its fragment. A reference with a scheme, such as
    /// `about:blank`, is its own URL. A reference with a scheme or a host keeps any `.` and `..`
    /// segments in its path as they were written, where RFC 3986 §5.2.2 would remove them.
    ///
    /// A reference with a userinfo, such as `https://user@example.com/`, throws, whatever its
    /// scheme: RFC 9110 §10.1.3 says "A user agent MUST NOT include the fragment and userinfo
    /// components of the URI reference [URI], if any, when generating the Referer field value",
    /// and §4.2.4 has a recipient treat a userinfo in an `http` or `https` reference as an error.
    /// A userinfo in `context` is the caller's, and a relative reference keeps it.
    ///
    /// The field takes a single URI, so a `Referer` field on more than one line, which
    /// ``HTTPTypes/HTTPFields/value(_:context:)`` hands in joined with a comma and a space,
    /// throws: the joined text holds a space.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: The URL to resolve the reference against: the request's target URI
    ///     (RFC 9110 §10.1.3).
    /// - Throws: ``MalformedContextField`` when `fieldValue` is not one absolute-URI or
    ///   partial-URI, such as a reference with a fragment, when it has a userinfo, or when it
    ///   resolves to a URL with no scheme, as a relative one does against a `context` without a
    ///   scheme.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` and `context`.
    public init(_ fieldValue: String, context: URL) throws(MalformedContextField) {
        // Referer = absolute-URI / partial-URI (RFC 9110 §10.1.3), read as Content-Location reads
        // the same grammar. The string overload of parse appends End(), so a space, tab or `#`
        // inside the reference throws.
        do {
            let (reference, url) = try AbsoluteOrPartialURI(base: context).parse(fieldValue)
            // §10.1.3's userinfo rule binds every scheme, where §4.2.4's, which
            // URL(uriReference:resolvedAgainst:) applies, binds http and https alone.
            guard !reference.utf8.hasUserinfo else { throw MalformedContextField() }
            self.init(reference: reference, url: url)
        } catch {
            throw MalformedContextField()
        }
    }

    /// The absolute-URI or partial-URI as it is sent, as it was written.
    ///
    /// - Complexity: O(1).
    public var fieldValue: String { reference }

    /// `Referer`.
    public static var fieldName: HTTPField.Name { .referer }
}
