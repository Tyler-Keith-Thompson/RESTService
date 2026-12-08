import HTTPTypes

/// The value of a `Proxy-Authorization` request header field (RFC 9110 §11.7.2): the credentials
/// a client authenticates itself to a proxy with.
///
/// It has the grammar of ``Authorization`` and is read the same way. A proxy that refuses the
/// credentials answers 407 Proxy Authentication Required, which throws
/// `HTTPClientError.proxyAuthenticationRequired` carrying the response, whose
/// `ProxyAuthenticate` field says what it accepts.
///
/// Its description, like that of its ``Credentials``, names the scheme alone.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct ProxyAuthorization: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The credentials the field sends.
    public let credentials: Credentials

    /// A `Proxy-Authorization` value sending `credentials`.
    ///
    /// - Parameter credentials: The credentials.
    public init(_ credentials: Credentials) {
        self.credentials = credentials
    }
}

extension ProxyAuthorization {
    /// Parses a `Proxy-Authorization` field value: `credentials` (RFC 9110 §11.4), as
    /// ``Authorization/init(_:context:)`` does.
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

    /// The value as it is sent, as ``Authorization/fieldValue`` is.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        credentials.fieldValue
    }

    /// `Proxy-Authorization`.
    public static var fieldName: HTTPField.Name { .proxyAuthorization }
}

extension ProxyAuthorization: ISOLatin1FlaggedFieldValue {
    /// Parses a `Proxy-Authorization` field value given as ISO-8859-1 text, read from bytes that aren't all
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
