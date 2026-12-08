import HTTPTypes

/// The value of an `Authorization` request header field (RFC 9110 §11.6.2): the credentials a
/// client authenticates itself to an origin server with.
///
/// Set it in a request modifier:
///
/// ```swift
/// let work = client.get(url) {
///     var request = $0
///     request.headerFields.setValue(Authorization(try .bearer(await tokens.current)))
///     return request
/// }
/// ```
///
/// A server that refuses the credentials answers 401 Unauthorized, which throws
/// `HTTPClientError.unauthorized` carrying the response, whose `WWWAuthenticate` field says
/// what it accepts. Getting new credentials and trying again is for the caller to compose.
///
/// Its description, like that of its ``Credentials``, names the scheme alone.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct Authorization: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The credentials the field sends.
    public let credentials: Credentials

    /// An `Authorization` value sending `credentials`.
    ///
    /// - Parameter credentials: The credentials.
    public init(_ credentials: Credentials) {
        self.credentials = credentials
    }
}

extension Authorization {
    /// Parses an `Authorization` field value: `credentials`,
    /// `auth-scheme [ 1*SP ( token68 / #auth-param ) ]` (RFC 9110 §11.4).
    ///
    /// The grammar is followed exactly:
    ///
    /// - The scheme is a token, read in any case (§11.1), followed by one or more spaces before a
    ///   token68 or the parameters; a tab there throws.
    /// - A token68 is the whole rest of the value, such as `Bearer mF_9.B5f-4.1JqM` or
    ///   `Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==`, and nothing but whitespace may follow it.
    /// - Parameters are `name=value`, with optional whitespace (BWS) around the `=` and a value
    ///   read as a token or a quoted-string (§11.2), the latter without its quotes and each
    ///   quoted-pair read as the character after the backslash. They are separated by commas, read
    ///   as RFC 9110 §5.6.1.2 has a recipient read a list, so empty elements are skipped.
    /// - A parameter given twice throws, its names compared case-insensitively: RFC 9110 §11.2
    ///   allows each name once per challenge, and credentials are held to the same rule.
    /// - Spaces and tabs around the whole value are ignored.
    ///
    /// The field takes one set of credentials, so an `Authorization` field on more than one line,
    /// which `HTTPFields.value(_:)` hands in joined with a comma, throws unless the
    /// joined text happens to be one list of parameters.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: `MalformedAuthentication` when `fieldValue` does not follow the grammar.
    /// - Complexity: O(*n* + *k*), where *n* is the length of `fieldValue` in UTF-8 and *k* the
    ///   number of parameters.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedAuthentication) {
        self.init(try Credentials(parsing: fieldValue))
    }

    /// The value as it is sent: the scheme, then a space and the token68, or a space and the
    /// parameters separated by a comma and a space.
    ///
    /// A parameter's value is sent as a token when it is one and as a quoted-string otherwise,
    /// escaping only `"` and `\` (RFC 9110 §5.6.4), and a `realm` always as a quoted-string
    /// (§11.5).
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        credentials.fieldValue
    }

    /// `Authorization`.
    public static var fieldName: HTTPField.Name { .authorization }
}

extension Authorization: ISOLatin1FlaggedFieldValue {
    /// Parses an `Authorization` field value given as ISO-8859-1 text, read from bytes that aren't all
    /// UTF-8, as ``init(_:context:)`` does, and records that it was.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value, each byte as the character of the same number.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: `MalformedAuthentication` when `fieldValue` is not a value of the field.
    public init(isoLatin1FieldValue fieldValue: String, context: Void = ()) throws(MalformedAuthentication) {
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
