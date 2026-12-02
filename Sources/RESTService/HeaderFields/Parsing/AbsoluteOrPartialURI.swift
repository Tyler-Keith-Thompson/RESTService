import Foundation
internal import Parsing

/// Reads a field value that is `absolute-URI / partial-URI` (RFC 9110 §4.1), with OWS around it,
/// as `Content-Location` (§8.7) and `Referer` (§10.1.3) are, and resolves it against `base`: the
/// reference as written, and the URL it refers to.
///
/// The two together are a URI-reference (RFC 3986 §4.1) with no fragment: RFC 9110 §4.1 defines
/// `partial-URI = relative-part [ "?" query ]` for elements "that can contain a relative URI but
/// not a fragment component", and RFC 3986 §4.3's absolute-URI has none either. So a `#` fails
/// the parse. The reference is otherwise read as `Location` reads one, through
/// `URL(uriReference:resolvedAgainst:)`, which also refuses a userinfo in an `http` or `https`
/// reference (RFC 9110 §4.2.4).
struct AbsoluteOrPartialURI: Parser {
    /// The URL a relative reference resolves against: the target URI (RFC 9110 §8.7, §10.1.3).
    let base: URL

    var body: some Parser<Substring.UTF8View, (reference: String, url: URL)> {
        // absolute-URI / partial-URI, with OWS around a field value (RFC 9110 §4.1, §5.5). A
        // space or tab inside the reference stops the reference, and the text after it fails the
        // caller's End(); so does a `#`, which neither form holds and which is allowed nowhere
        // else in a URI (RFC 3986 §2.2, §3.5).
        Parse {
            OptionalWhitespace()
            Prefix { (byte: UInt8) in !byte.isWhitespace && byte != UInt8(ascii: "#") }
            OptionalWhitespace()
        }
        .compactMap { (referenceBytes: Substring.UTF8View) -> (reference: String, url: URL)? in
            let reference = String(decoding: referenceBytes, as: UTF8.self)
            return URL(uriReference: reference, resolvedAgainst: base).map { (reference, $0) }
        }
    }
}
