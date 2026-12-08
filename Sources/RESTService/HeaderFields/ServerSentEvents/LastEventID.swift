import HTTPTypes

// Checked with swift-http-types' own rule for a field value rather than a grammar of this
// package's: WHATWG HTML §9.2.4 gives the field no grammar beyond "essentially any UTF-8 encoded
// string, that does not contain U+0000 NULL, U+000A LF, or U+000D CR", and what HTTP can carry of
// that is RFC 9110 §5.5's field-value, which `HTTPField.isValidValue` checks:
//
//     field-value   = *field-content
//     field-content = field-vchar [ 1*( SP / HTAB / field-vchar ) field-vchar ]
//     field-vchar   = VCHAR / obs-text
//
// A value it refuses throws rather than being sent changed, as HTTPField's setter would change it
// (each invalid byte to a space), and the server would resume from an ID it never sent.
/// The value of a `Last-Event-ID` request header field (WHATWG HTML §9.2.4): the last event ID
/// of an event stream, sent when reconnecting so the server can resume after that event.
///
/// Read the ID from the stream's ``ServerSentEventSequence/Iterator/lastEventID`` and pass it to
/// ``RESTService/serverSentEvents(_:method:body:lastEventID:requestModifier:consumingEvents:)``.
/// An empty ID means the stream set none, and WHATWG HTML §9.2.3 sends the field only when it
/// isn't empty, so send no field for it:
///
/// ```swift
/// let id = iterator.lastEventID
/// let lastEventID = try id.isEmpty ? nil : LastEventID(id)
/// ```
///
/// A stream may set an ID that HTTP can't carry: one starting or ending with a space or tab, or
/// holding a control character. That throws ``MalformedLastEventID``. Reading it with `try?`
/// instead would give `nil`, and the stream would resume from its start.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct LastEventID: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The ID, as the event stream's `id:` field set it.
    public let id: String
}

extension LastEventID {
    /// A value carrying the event ID `fieldValue`, or parses a `Last-Event-ID` field value, which
    /// is the ID as it was sent.
    ///
    /// The ID is sent as it is, so it must be a field value RFC 9110 §5.5 allows: no control
    /// characters (U+0000 through U+001F but tab, and U+007F) and no space or tab at either end.
    /// Characters beyond ASCII are allowed, and are sent as UTF-8 (WHATWG HTML §9.2.3). An empty ID
    /// throws, as WHATWG HTML §9.2.3 sends no field for one.
    ///
    /// A field on more than one line, which `HTTPFields.value(_:)` hands in joined
    /// with a comma and a space, reads as one ID holding them, as an ID may hold both.
    ///
    /// - Parameters:
    ///   - fieldValue: The ID.
    ///   - context: Nothing; the ID is all the value holds.
    /// - Throws: ``MalformedLastEventID`` when `fieldValue` is empty or is not a field value RFC
    ///   9110 §5.5 allows.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedLastEventID) {
        guard !fieldValue.isEmpty, HTTPField.isValidValue(fieldValue) else { throw MalformedLastEventID() }
        id = fieldValue
    }

    /// The value as it is sent: the ID.
    ///
    /// - Complexity: O(1).
    public var fieldValue: String { id }

    /// `Last-Event-ID`.
    public static var fieldName: HTTPField.Name {
        // "Last-Event-ID" is a token, the only thing `init?(_:)` checks, so the force unwrap can't
        // fire.
        HTTPField.Name("Last-Event-ID")!
    }
}

extension LastEventID: ISOLatin1FlaggedFieldValue {
    /// Parses a `Last-Event-ID` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedLastEventID`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Void = ()) throws(MalformedLastEventID) {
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
