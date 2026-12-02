import Foundation
import HTTPTypes
internal import Parsing

/// The value of a `Content-Location` header field (RFC 9110 §8.7): a URI identifying a resource
/// whose representation is the one this message's content holds.
///
/// RFC 9110 §8.7 defines it:
///
/// > `Content-Location = absolute-URI / partial-URI`
/// >
/// > The field value is either an absolute-URI or a partial-URI. In the latter case (Section 4),
/// > the referenced URI is relative to the target URI ([URI], Section 5).
///
/// A partial-URI may be relative, so reading it takes the URL to resolve it against: the URL the
/// response came from, ``RESTServiceResponse/url``. When the field's URL is that URL, §8.7 lets a
/// recipient read the content as the resource's current representation, such as the new state
/// of a resource a PUT or POST changed:
///
/// ```swift
/// let output = try await client.put(document, body: payload).execute()
/// let location = try output.response.headerFields.value(ContentLocation.self, context: output.url)
/// let isCurrentRepresentation = location?.url == output.url
/// ```
///
/// After a redirect the context is the URL the redirected request reached, not the one first
/// asked for, as RFC 3986 §5.1.3 makes the URI of the last request the base.
public struct ContentLocation: HTTPFieldValue {
    /// The absolute-URI or partial-URI as the field wrote it, which ``fieldValue`` sends.
    public let reference: String
    /// The URL ``reference`` refers to, resolved against the base URL it was read with
    /// (RFC 3986 §5.2).
    public let url: URL
}

extension ContentLocation {
    /// Parses a `Content-Location` field value, an absolute-URI or a partial-URI (RFC 9110
    /// §8.7), and resolves it against `context`.
    ///
    /// The two together are a URI-reference (RFC 3986 §4.1) with no fragment: RFC 9110 §4.1
    /// defines `partial-URI = relative-part [ "?" query ]` for elements "that can contain a
    /// relative URI but not a fragment component", and RFC 3986 §4.3's absolute-URI has none
    /// either. So a `#` throws. Otherwise the value is read as a ``Location`` value is: it follows
    /// RFC 3986's grammar exactly, so characters it doesn't allow, such as a space, a `"` or
    /// anything beyond ASCII, throw, as does a percent sign not followed by two hexadecimal
    /// digits. Spaces and tabs around the value are ignored. A relative reference resolves as
    /// RFC 3986 §5.2 says: `/a` replaces the base's path, `a` and `../a` resolve against its
    /// directory, `?q` keeps its path, `//host` keeps its scheme, and an empty reference is the
    /// base without its fragment. A reference with a scheme is its own URL. A reference with a
    /// scheme or a host keeps any `.` and `..` segments in its path as they were written, where
    /// RFC 3986 §5.2.2 would remove them.
    ///
    /// A reference that gives an `http` or `https` URL a userinfo, such as
    /// `https://bank.example@evil.example/`, throws: RFC 9110 §4.2.4 forbids a sender to generate
    /// one and has a recipient treat one as an error, as it is likely there to hide the host. A
    /// userinfo in `context` is the caller's, and a relative reference keeps it.
    ///
    /// The field takes a single URI, so a `Content-Location` field on more than one line, which
    /// ``HTTPTypes/HTTPFields/value(_:context:)`` hands in joined with a comma and a space,
    /// throws: the joined text holds a space.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: The URL to resolve the reference against, the target URI (RFC 9110 §8.7):
    ///     the URL the response came from, ``RESTServiceResponse/url``, which is the one a
    ///     redirected request ended at (RFC 3986 §5.1.3).
    /// - Throws: ``MalformedRepresentationMetadata`` when `fieldValue` is not one absolute-URI or
    ///   partial-URI, such as a reference with a fragment, when it resolves to a URL with no
    ///   scheme, as a relative one does against a `context` without a scheme, or when it gives an
    ///   `http` or `https` URL a userinfo.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` and `context`.
    public init(_ fieldValue: String, context: URL) throws(MalformedRepresentationMetadata) {
        // Content-Location = absolute-URI / partial-URI, with OWS around a field value (RFC 9110
        // §8.7, §5.5). A space or tab inside the reference stops the reference, and the text
        // after it fails the parse's end. Neither form has a fragment, and `#` is allowed
        // nowhere else in a URI (RFC 3986 §2.2, §3.5), so the reference is a URI-reference
        // without one, which URL(uriReference:resolvedAgainst:) reads as it does for Location.
        let referenceParser = Parse(input: Substring.UTF8View.self) {
            OptionalWhitespace()
            Prefix { (byte: UInt8) in byte != 0x20 && byte != 0x09 }
            OptionalWhitespace()
        }
        guard let referenceBytes = try? referenceParser.parse(fieldValue), !referenceBytes.contains(UInt8(ascii: "#")) else {
            throw MalformedRepresentationMetadata()
        }
        let reference = String(decoding: referenceBytes, as: UTF8.self)
        guard let url = URL(uriReference: reference, resolvedAgainst: context) else { throw MalformedRepresentationMetadata() }
        self.init(reference: reference, url: url)
    }

    /// The absolute-URI or partial-URI as it is sent, as it was written.
    ///
    /// - Complexity: O(1).
    public var fieldValue: String { reference }

    /// `Content-Location`.
    public static var fieldName: HTTPField.Name { .contentLocation }
}
