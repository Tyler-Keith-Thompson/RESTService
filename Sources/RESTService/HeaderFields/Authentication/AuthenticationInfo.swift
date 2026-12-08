import HTTPTypes

/// The value of an `Authentication-Info` response header field (RFC 9110 §11.6.3): parameters an
/// authentication scheme sends once the client's credentials have been accepted.
///
/// RFC 9110 §11.6.3 describes the field:
///
/// > HTTP authentication schemes can use the "Authentication-Info" response field to communicate
/// > information after the client's authentication credentials have been accepted. This
/// > information can include a finalization message from the server (e.g., it can contain the
/// > server authentication).
/// >
/// > The field value is a list of parameters (name/value pairs), using the "auth-param" syntax
/// > defined in Section 11.3. This specification only describes the generic format;
/// > authentication schemes using Authentication-Info will define the individual parameters. The
/// > "Digest" Authentication Scheme, for instance, defines multiple parameters in Section 3.5 of
/// > [RFC7616].
/// >
/// >   Authentication-Info = #auth-param
/// >
/// > The Authentication-Info field can be used in any HTTP response, independently of request
/// > method and status code. Its semantics are defined by the authentication scheme indicated by
/// > the Authorization header field (Section 11.6.2) of the corresponding request.
///
/// Read a parameter by name with ``subscript(parameter:)``:
///
/// ```swift
/// let info = try response.headerFields.value(AuthenticationInfo.self)
/// let nextNonce = info?[parameter: "nextnonce"]
/// ```
///
/// Equality compares the parameters in order, their names case-insensitively and their values
/// exactly, as `AuthenticationParameter` does.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// `HTTPFieldValue` describes.
public struct AuthenticationInfo: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The parameters, in the order they were written, no two with the same name.
    public let parameters: [AuthenticationParameter]

    /// An `Authentication-Info` value of `parameters`, sent in order.
    ///
    /// - Parameter parameters: The auth-params. An empty list sends an empty field value, which
    ///   the list grammar allows.
    /// - Throws: `MalformedAuthentication` when two parameters have the same name, compared
    ///   case-insensitively, as ``init(_:context:)`` describes.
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

extension AuthenticationInfo {
    /// Parses an `Authentication-Info` field value, `#auth-param` (RFC 9110 §11.6.3).
    ///
    /// Each parameter follows RFC 9110 §11.2:
    ///
    /// > auth-param     = token BWS "=" BWS ( token / quoted-string )
    ///
    /// The list is read as RFC 9110 §5.6.1.2 has a recipient read one:
    ///
    /// - Elements are separated by commas, with optional spaces and tabs around each, and empty
    ///   elements are skipped. A field on more than one line, joined with a comma, reads as one
    ///   list, and a value with no parameters, such as an empty one, is the empty list.
    /// - A name is a token, read in any case. A value is a token or a quoted-string, the latter
    ///   read without its quotes and each quoted-pair read as the character after the backslash.
    ///   Optional whitespace (BWS) around the `=` is skipped.
    /// - A parameter given twice throws, its names compared case-insensitively. RFC 9110 §11.2
    ///   says "Authentication parameters are name/value pairs, where the name token is matched
    ///   case-insensitively and each parameter name MUST only occur once per challenge." This
    ///   field holds no challenge, but its parameters are read by name in the same way, so it is
    ///   held to the same rule: a duplicated `nextnonce` can't be read two ways.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: `MalformedAuthentication` when `fieldValue` breaks the grammar: a name that is
    ///   not a token, an element with no `=`, an `=` with no value after it, an unterminated
    ///   quoted-string, a backslash at its end or before a control character, a parameter given
    ///   twice, or two elements with no comma between them.
    /// - Complexity: O(*n* + *k*), where *n* is the length of `fieldValue` in UTF-8 and *k* the
    ///   number of parameters.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedAuthentication) {
        try self.init([AuthenticationParameter](parsing: fieldValue))
    }

    /// The value as it is sent: the parameters in order, separated by a comma and a space, the
    /// form RFC 9110 §5.6.1.1 has a sender generate.
    ///
    /// A parameter's value is sent as a token when it is one and as a quoted-string otherwise,
    /// escaping only `"` and `\` (RFC 9110 §5.6.4), and a `realm` always as a quoted-string
    /// (§11.5).
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        parameters.listFieldValue()
    }

    /// `Authentication-Info`.
    public static var fieldName: HTTPField.Name { .authenticationInfo }
}

extension AuthenticationInfo: ISOLatin1FlaggedFieldValue {
    /// Parses an `Authentication-Info` field value given as ISO-8859-1 text, read from bytes that aren't all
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
