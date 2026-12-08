import HTTPTypes

/// The value of a `Proxy-Authentication-Info` response header field (RFC 9110 §11.7.3):
/// parameters a proxy's authentication scheme sends once the client's proxy credentials have
/// been accepted.
///
/// It has the grammar of ``AuthenticationInfo`` and is read the same way. RFC 9110 §11.7.3
/// describes the field:
///
/// > The "Proxy-Authentication-Info" response header field is equivalent to Authentication-Info,
/// > except that it applies to proxy authentication (Section 11.3) and its semantics are defined
/// > by the authentication scheme indicated by the Proxy-Authorization header field (Section
/// > 11.7.2) of the corresponding request:
/// >
/// >   Proxy-Authentication-Info = #auth-param
/// >
/// > However, unlike Authentication-Info, the Proxy-Authentication-Info header field applies only
/// > to the next outbound client on the response chain.
///
/// Equality compares the parameters in order, their names case-insensitively and their values
/// exactly, as `AuthenticationParameter` does.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct ProxyAuthenticationInfo: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The parameters, in the order they were written, no two with the same name.
    public let parameters: [AuthenticationParameter]

    /// A `Proxy-Authentication-Info` value of `parameters`, sent in order.
    ///
    /// - Parameter parameters: The auth-params. An empty list sends an empty field value, which
    ///   the list grammar allows.
    /// - Throws: `MalformedAuthentication` when two parameters have the same name, compared
    ///   case-insensitively, as ``AuthenticationInfo/init(_:context:)`` describes.
    /// - Complexity: O(*k*), where *k* is the number of parameters.
    public init(_ parameters: [AuthenticationParameter]) throws(MalformedAuthentication) {
        guard parameters.hasDistinctNames else { throw MalformedAuthentication() }
        self.parameters = parameters
    }

    /// The value of the parameter named `name`, compared case-insensitively, or `nil` when the
    /// field has none by that name.
    ///
    /// - Parameter name: The parameter's name.
    /// - Complexity: O(*k*), where *k* is the number of parameters.
    public subscript(parameter name: String) -> String? {
        parameters.value(named: name)
    }
}

extension ProxyAuthenticationInfo {
    /// Parses a `Proxy-Authentication-Info` field value, `#auth-param` (RFC 9110 §11.7.3), as
    /// ``AuthenticationInfo/init(_:context:)`` does.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: `MalformedAuthentication` when `fieldValue` breaks the grammar or names a
    ///   parameter twice, compared case-insensitively.
    /// - Complexity: O(*n* + *k*), where *n* is the length of `fieldValue` in UTF-8 and *k* the
    ///   number of parameters.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedAuthentication) {
        try self.init([AuthenticationParameter](parsing: fieldValue))
    }

    /// The value as it is sent, as ``AuthenticationInfo/fieldValue`` is.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        parameters.listFieldValue()
    }

    /// `Proxy-Authentication-Info`.
    public static var fieldName: HTTPField.Name { .proxyAuthenticationInfo }
}

extension ProxyAuthenticationInfo: ISOLatin1FlaggedFieldValue {
    /// Parses a `Proxy-Authentication-Info` field value given as ISO-8859-1 text, read from bytes that aren't all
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
