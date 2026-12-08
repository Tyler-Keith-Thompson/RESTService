import HTTPTypes
internal import Parsing

/// The value of an `Accept-Encoding` header field (RFC 9110 §12.5.3): the content codings a user
/// agent accepts in a response, or a server in a later request's content, each with its weight,
/// in the order they were listed.
///
/// RFC 9110 §12.5.3 defines it:
///
/// > `Accept-Encoding = #( codings [ weight ] )`
/// >
/// > `codings = content-coding / "identity" / "*"`
/// >
/// > Each codings value MAY be given an associated quality value (weight) representing the
/// > preference for that encoding, as defined in Section 12.4.2. The asterisk "*" symbol in an
/// > Accept-Encoding field matches any available content coding not explicitly listed in the
/// > field.
///
/// and gives an empty value a meaning of its own:
///
/// > An Accept-Encoding header field with a field value that is empty implies that the user agent
/// > does not want any content coding in response.
///
/// So an empty ``preferences`` list asks for no content coding, while no field at all accepts
/// any. A server that refuses a request's content coding answers 415 Unsupported Media Type with
/// this field, which the client throws as ``HTTPClientError/unsupportedMediaType`` carrying the
/// response:
///
/// ```swift
/// let codings = try error.response?.headerFields.value(AcceptEncoding.self)?.preferences ?? []
/// ```
///
/// The value only reads and writes the preferences; choosing a coding from them is up to the
/// caller. Equality compares the preferences in order, each as ``Preference`` compares two.
public struct AcceptEncoding: HTTPFieldValue {
    /// The preferences, in the order they were written, a coding listed twice kept twice. Empty
    /// for a field that asks for no content coding.
    public let preferences: [Preference]

    /// An `Accept-Encoding` value of `preferences`, sent in order.
    ///
    /// - Parameter preferences: The preferences. An empty list sends an empty field value, which
    ///   RFC 9110 §12.5.3 reads as asking for no content coding.
    public init(_ preferences: [Preference]) {
        self.preferences = preferences
    }
}

extension AcceptEncoding {
    /// Parses an `Accept-Encoding` field value, `#( codings [ weight ] )` (RFC 9110 §12.5.3).
    ///
    /// Each element is a ``Coding``: a content coding, a token (§8.4.1), `identity` in any case,
    /// or `*`. It is optionally followed by a weight: `;q=` with optional spaces and tabs around
    /// the `;`, the `q` in either case, and a qvalue (§12.4.2). An element with no weight has a weight of 1. The list
    /// is read as §5.6.1.2 has a recipient read one: elements separated by commas, with optional
    /// spaces and tabs around each, and empty elements skipped. A field on more than one line,
    /// joined with a comma, reads as one list.
    ///
    /// A value with no elements, such as an empty one, is the empty list, which §12.5.3 reads as
    /// asking for no content coding.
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
            // Accept-Encoding = #( codings [ weight ] ) (RFC 9110 §12.5.3), in §5.6.1.2's
            // recipient list form. The string overload of parse appends End(), so a byte after
            // the list that is not a comma throws. An empty value, or one of empty elements
            // only, parses to no preferences: §12.5.3 lists `Accept-Encoding:` among its examples
            // and reads it as "does not want any content coding in response".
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

    /// `Accept-Encoding`.
    public static var fieldName: HTTPField.Name { .acceptEncoding }
}
