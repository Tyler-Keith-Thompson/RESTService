import HTTPTypes
internal import Parsing

/// The value of an `Accept-Patch` header field (RFC 5789 §3.1): the patch document formats the
/// server accepts for the target resource, as media types, in the order the server listed them.
///
/// RFC 5789 §3.1 defines it:
///
/// > This specification introduces a new response header Accept-Patch used to specify the patch
/// > document formats accepted by the server. Accept-Patch SHOULD appear in the OPTIONS response
/// > for any resource that supports the use of the PATCH method. The presence of the Accept-Patch
/// > header in response to any method is an implicit indication that PATCH is allowed on the
/// > resource identified by the Request-URI. The presence of a specific patch document format in
/// > this header indicates that that specific format is allowed on the resource identified by the
/// > Request-URI.
/// >
/// > `Accept-Patch = "Accept-Patch" ":" 1#media-type`
/// >
/// > The Accept-Patch header specifies a comma-separated listing of media-types (with optional
/// > parameters) as defined by [RFC2616], Section 3.7.
/// >
/// > Example:
/// >
/// > `Accept-Patch: text/example;charset=utf-8`
///
/// RFC 5789 §2.2 says when a server sends it with an error:
///
/// > Unsupported patch document: Can be specified using a 415 (Unsupported Media Type) response
/// > when the client sends a patch document format that the server does not support for the
/// > resource identified by the Request-URI. Such a response SHOULD include an Accept-Patch
/// > response header as described in Section 3.1 to notify the client what patch document media
/// > types are supported.
///
/// A 415 throws `HTTPClientError.unsupportedMediaType` carrying the response, so read the field
/// from the error:
///
/// ```swift
/// do {
///     return try await client.patch(url, body: mergePatch).execute()
/// } catch let error as HTTPClientError where error == .unsupportedMediaType {
///     let formats = try error.response?.headerFields.value(AcceptPatch.self)?.mediaTypes ?? []
///     throw PatchFormatUnsupported(accepted: formats)
/// }
/// ```
///
/// Each element is a ``MediaType``, compared as RFC 9110 §8.3.1 has media types compared.
/// Equality compares the media types in order.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct AcceptPatch: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The media types, at least one, in the order they were written, a media type listed twice
    /// kept twice.
    public let mediaTypes: [MediaType]

    /// An `Accept-Patch` value of `mediaTypes`, sent in order.
    ///
    /// - Parameter mediaTypes: The media types, at least one.
    /// - Throws: ``MalformedMediaType`` when `mediaTypes` is empty, as `1#media-type` (RFC 5789
    ///   §3.1) requires at least one.
    public init(_ mediaTypes: [MediaType]) throws(MalformedMediaType) {
        guard !mediaTypes.isEmpty else { throw MalformedMediaType() }
        self.mediaTypes = mediaTypes
    }
}

extension AcceptPatch {
    /// Parses an `Accept-Patch` field value, `1#media-type` (RFC 5789 §3.1), where each media type
    /// is `type "/" subtype parameters` (RFC 9110 §8.3.1), read as ``MediaType/init(_:context:)``
    /// reads one.
    ///
    /// The list is read as RFC 9110 §5.6.1.2 has a recipient read one: media types separated by
    /// commas, with optional spaces and tabs around each, and empty elements such as
    /// `text/a, ,text/b,` skipped. A field on more than one line, joined with a comma, reads as one
    /// list. A comma inside a quoted parameter value, as in `text/a;p="x,y"`, belongs to the value.
    /// Empty elements don't count, so a value with no media type, such as an empty one or `, ,`,
    /// throws: §3.1 requires at least one.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedMediaType`` when the value holds no media type, an element is not a
    ///   media type ``MediaType/init(_:context:)`` would read, or two media types have no comma
    ///   between them.
    /// - Complexity: O(*n*) on average, where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedMediaType) {
        let mediaTypes: [MediaType]
        do {
            // Accept-Patch = 1#media-type (RFC 5789 §3.1), in RFC 9110 §5.6.1.2's recipient list
            // form. The string overload of parse appends End(), so a byte after the list that is
            // not a comma throws. Empty elements don't count toward the 1, which the initializer
            // checks. MediaType's parser reads OWS around the media type; the list has already
            // read the OWS before one, so only the OWS before the next comma is the element's.
            mediaTypes = try CommaSeparatedList { MediaType.parser() }.parse(fieldValue)
        } catch {
            throw MalformedMediaType()
        }
        try self.init(mediaTypes)
    }

    /// The value as it is sent: the media types in order, each as ``MediaType/fieldValue`` sends
    /// it, separated by a comma and a space, the form RFC 9110 §5.6.1.1 has a sender generate.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        mediaTypes.map(\.fieldValue).joined(separator: ", ")
    }

    /// `Accept-Patch`.
    public static var fieldName: HTTPField.Name {
        // swift-http-types names no Accept-Patch. "Accept-Patch" is a token, the only thing
        // `init?(_:)` checks, so the force unwrap can't fire.
        HTTPField.Name("Accept-Patch")!
    }
}

extension AcceptPatch: ISOLatin1FlaggedFieldValue {
    /// Parses an `Accept-Patch` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedMediaType`` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Void = ()) throws(MalformedMediaType) {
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
