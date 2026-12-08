import HTTPTypes
internal import Parsing

/// The value of an `Accept` header field (RFC 9110 §12.5.1): the media types a user agent prefers
/// in a response, or a server in a later request's content, each with its weight, in the order
/// they were listed.
///
/// RFC 9110 §12.5.1 defines it:
///
/// > The "Accept" header field can be used by user agents to specify their preferences regarding
/// > response media types.
/// >
/// > `Accept = #( media-range [ weight ] )`
/// >
/// > Each media-range might be followed by optional applicable media type parameters (e.g.,
/// > charset), followed by an optional "q" parameter for indicating a relative weight
/// > (Section 12.4.2).
///
/// Set it on a request, or read it from a response:
///
/// ```swift
/// let json = try MediaRange(type: "application", subtype: "json")
/// let anything = try MediaRange(type: "*", subtype: "*")
/// request.headerFields.setValue(try Accept([
///     Accept.Preference(mediaRange: json, quality: QualityValue(thousandths: 1000)),
///     Accept.Preference(mediaRange: anything, quality: QualityValue(thousandths: 100)),
/// ]))
/// let preferences = try response.headerFields.value(Accept.self)?.preferences ?? []
/// ```
///
/// The value only reads and writes the preferences; choosing a representation from them is up to
/// the caller. Equality compares the preferences in order, each media range as ``MediaRange``
/// compares two.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct Accept: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The preferences, in the order they were written, a media range listed twice kept twice.
    public let preferences: [Preference]

    /// An `Accept` value of `preferences`, sent in order.
    ///
    /// - Parameter preferences: The preferences. An empty list sends an empty field value.
    public init(_ preferences: [Preference]) {
        self.preferences = preferences
    }
}

extension Accept {
    /// Parses an `Accept` field value, `#( media-range [ weight ] )` (RFC 9110 §12.5.1).
    ///
    /// The grammar is followed exactly:
    ///
    /// - A media range is `*/*`, `type/*` or `type/subtype`, each a token (§5.6.2), followed by
    ///   media type parameters as ``MediaType/init(_:context:)`` reads them: `;` with optional
    ///   spaces and tabs around it, then `name=value` with the value a token or a quoted-string.
    /// - A parameter named `q`, in either case, is the weight wherever it sits among the
    ///   parameters, as §12.5.1 has a recipient read it. Its value is a qvalue (§12.4.2): `0` or
    ///   `1`, optionally followed by a point and up to three digits, all zeros after a `1`. An
    ///   element with no `q` has a weight of 1.
    /// - The list is read as §5.6.1.2 has a recipient read one: elements separated by commas,
    ///   with optional spaces and tabs around each, and empty elements skipped. A field on more
    ///   than one line, joined with a comma, reads as one list.
    ///
    /// A value with no elements, such as an empty one, is the empty list. RFC 9110 gives an empty
    /// `Accept` no meaning of its own; what a recipient makes of it is up to the recipient.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedContentNegotiation`` when an element is not a media range, a
    ///   parameter is malformed or given twice, a `q` is not a qvalue (such as `q=1.5`, `q=.5`,
    ///   `q=0.0001` or a quoted one) or is given twice, or two elements have no comma between
    ///   them.
    /// - Complexity: O(*n*) on average, where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedContentNegotiation) {
        do {
            // Accept = #( media-range [ weight ] ) (RFC 9110 §12.5.1), in §5.6.1.2's recipient
            // list form. The string overload of parse appends End(), so a byte after the list
            // that is not a comma throws. `#` allows no elements at all (§5.6.1), so an empty
            // value parses, to no preferences.
            self.init(try CommaSeparatedList { Preference.parser() }.parse(fieldValue))
        } catch {
            throw MalformedContentNegotiation()
        }
    }

    /// The value as it is sent: the preferences in order, separated by a comma and a space, the
    /// form RFC 9110 §5.6.1.1 has a sender generate, each `q` after its media range's
    /// parameters and left out when it is 1; empty for no preferences.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        preferences.map(\.fieldValue).joined(separator: ", ")
    }

    /// `Accept`.
    public static var fieldName: HTTPField.Name { .accept }
}

extension Accept: ISOLatin1FlaggedFieldValue {
    /// Parses an `Accept` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedContentNegotiation`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Void = ()) throws(MalformedContentNegotiation) {
        try self.init(flaggingISOLatin1FieldValue: fieldValue, context: context)
    }

    /// The value's serialized text as ISO-8859-1 bytes, for a value read as ISO-8859-1, or `nil`
    /// for any other.
    ///
    /// - Complexity: O(*n*), where *n* is the length of ``fieldValue``.
    public var isoLatin1FieldValueBytes: [UInt8]? {
        flaggedISOLatin1FieldValueBytes
    }
}
