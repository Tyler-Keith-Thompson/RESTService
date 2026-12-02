import HTTPTypes
internal import Parsing

/// The value of an `Accept-Charset` header field (RFC 9110 §12.5.2): the charsets a user agent
/// prefers in textual response content, each with its weight, in the order they were listed.
///
/// RFC 9110 §12.5.2 defines it:
///
/// > `Accept-Charset = #( ( token / "*" ) [ weight ] )`
/// >
/// > Charset names are defined in Section 8.3.2. A user agent MAY associate a quality value with
/// > each charset to indicate the user's relative preference for that charset, as defined in
/// > Section 12.4.2.
/// >
/// > The special value "*", if present in the Accept-Charset header field, matches every charset
/// > that is not mentioned elsewhere in the field.
///
/// §12.5.2 also notes that the field is deprecated: UTF-8 is nearly everywhere, and the field
/// makes passive fingerprinting easier. The client sends none of its own.
///
/// ```swift
/// let preferences = try request.headerFields.value(AcceptCharset.self)?.preferences ?? []
/// ```
///
/// The value only reads and writes the preferences; choosing a charset from them is up to the
/// caller. Equality compares the preferences in order, each as ``Preference`` compares two.
public struct AcceptCharset: HTTPFieldValue {
    /// The preferences, in the order they were written, a charset listed twice kept twice.
    public let preferences: [Preference]

    /// An `Accept-Charset` value of `preferences`, sent in order.
    ///
    /// - Parameter preferences: The preferences. An empty list sends an empty field value.
    public init(_ preferences: [Preference]) {
        self.preferences = preferences
    }
}

extension AcceptCharset {
    /// Parses an `Accept-Charset` field value, `#( ( token / "*" ) [ weight ] )` (RFC 9110
    /// §12.5.2).
    ///
    /// Each element is a charset's name, a token (§5.6.2), or `*`, optionally followed by a
    /// weight: `;q=` with optional spaces and tabs around the `;`, the `q` in either case, and a
    /// qvalue (§12.4.2). An element with no weight has a weight of 1. The list is read as
    /// §5.6.1.2 has a recipient read one: elements separated by commas, with optional spaces and
    /// tabs around each, and empty elements skipped. A field on more than one line, joined with a
    /// comma, reads as one list.
    ///
    /// A value with no elements, such as an empty one, is the empty list. RFC 9110 gives an empty
    /// `Accept-Charset` no meaning of its own.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedContentNegotiation`` when an element is not a token, a `;` after it
    ///   isn't followed by `q=` and a qvalue (such as `q=1.5`, `q=.5` or `q=0.0001`), or two
    ///   elements have no comma between them.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedContentNegotiation) {
        do {
            // Accept-Charset = #( ( token / "*" ) [ weight ] ) (RFC 9110 §12.5.2), in §5.6.1.2's
            // recipient list form. The string overload of parse appends End(), so a byte after
            // the list that is not a comma throws. `#` allows no elements at all (§5.6.1), so an
            // empty value parses, to no preferences.
            self.init(try CommaSeparatedList { Preference.parser() }.parse(fieldValue))
        } catch {
            throw MalformedContentNegotiation()
        }
    }

    /// The value as it is sent: the preferences in order, separated by a comma and a space, the
    /// form RFC 9110 §5.6.1.1 has a sender generate, each `q` left out when it is 1; empty for
    /// no preferences.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        preferences.map(\.fieldValue).joined(separator: ", ")
    }

    /// `Accept-Charset`.
    public static var fieldName: HTTPField.Name {
        // swift-http-types names no Accept-Charset. "Accept-Charset" is a token, the only thing
        // `init?(_:)` checks, so the force unwrap can't fire.
        HTTPField.Name("Accept-Charset")!
    }
}
