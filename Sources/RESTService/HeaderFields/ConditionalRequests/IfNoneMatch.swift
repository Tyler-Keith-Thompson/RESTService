import HTTPTypes

/// The value of an `If-None-Match` request header field (RFC 9110 §13.1.2): a request that applies
/// only if the resource has no current representation, or none whose entity tag is in a list.
///
/// A GET with the entity tags of the copies a client has stored lets the server answer 304 Not
/// Modified when one of them is still current, which a ``RESTService/RESTService`` request returns
/// as its response rather than throwing. RFC 9110 §13.1.2 has a client revalidating stored
/// responses send their tags this way:
///
/// ```swift
/// let output = try await client.get(url) {
///     var request = $0
///     request.headerFields.setValue(IfNoneMatch.entityTags([storedTag]))
///     return request
/// }.execute()
/// let isStoredCopyCurrent = output.response.status == .notModified
/// ```
///
/// ``any`` on a PUT creates a resource only if it doesn't exist yet. When the condition fails on a
/// method other than GET or HEAD, the server answers 412 Precondition Failed, which throws
/// `HTTPClientError.preconditionFailed`. The server compares the tags with the weak comparison
/// (``EntityTag/weakly(matches:)``), and ignores ``IfModifiedSince`` in a request that has this
/// field (RFC 9110 §13.2.2).
///
/// Read from a field whose bytes aren't all UTF-8, each tag holds its opaque tag as ISO-8859-1
/// text and keeps the bytes it was read from, as ``EntityTag`` describes, so equality compares
/// those bytes and `HTTPFields.setValue(_:)` sends them.
public enum IfNoneMatch: HTTPFieldValue {
    /// `*`: the resource has no current representation.
    case any
    /// The selected representation's entity tag weakly matches none of these. An empty list is a
    /// condition every representation meets.
    case entityTags([EntityTag])
}

extension IfNoneMatch {
    /// Parses an `If-None-Match` field value: `*`, or a list of entity tags (RFC 9110 §13.1.2).
    ///
    /// The list is read as RFC 9110 §5.6.1.2 has a recipient read one: tags separated by commas,
    /// with optional spaces and tabs around each, and empty elements such as `"a", ,"b",` skipped.
    /// Each tag follows ``EntityTag/init(_:context:)``'s grammar, and a comma inside a tag's quotes
    /// belongs to the tag. A field on more than one line, joined with a comma, reads as one list.
    /// A value with no tags at all, such as an empty one, is the list grammar's empty list.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedEntityTag`` when an element is not an entity tag, two tags have no
    ///   comma between them, or `*` comes with anything but whitespace, which RFC 9110 §13.1.2
    ///   calls syntactically invalid.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedEntityTag) {
        self = try [EntityTag].entityTagsOrAny(fieldValue).map(Self.entityTags) ?? .any
    }

    /// The value as it is sent: `*`, or the tags separated by a comma and a space.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        switch self {
        case .any: "*"
        case .entityTags(let entityTags): entityTags.listFieldValue
        }
    }

    /// `If-None-Match`.
    public static var fieldName: HTTPField.Name { .ifNoneMatch }
}

// Each tag records whether it was read as ISO-8859-1, rather than the list, so a list a caller
// makes of tags read from an `ETag` field sends each as the bytes it came as.
extension IfNoneMatch: ISOLatin1FieldValue {
    /// Parses an `If-None-Match` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedEntityTag`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Void = ()) throws(MalformedEntityTag) {
        self = try [EntityTag].entityTagsOrAny(fieldValue).map { Self.entityTags($0.readAsISOLatin1) } ?? .any
    }

    /// The value's serialized text as ISO-8859-1 bytes, each entity tag read as ISO-8859-1 sent
    /// as the bytes it came as, or `nil` when no tag was read that way.
    ///
    /// - Complexity: O(*n*), where *n* is the length of ``fieldValue``.
    public var isoLatin1FieldValueBytes: [UInt8]? {
        switch self {
        case .any: nil
        case .entityTags(let entityTags): entityTags.isoLatin1ListFieldValueBytes
        }
    }
}
