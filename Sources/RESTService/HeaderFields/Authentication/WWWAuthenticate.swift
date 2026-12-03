import HTTPTypes

/// The value of a `WWW-Authenticate` response header field (RFC 9110 §11.6.1): the challenges an
/// origin server accepts credentials for, in the order it sent them.
///
/// A 401 Unauthorized carries one, and throws ``HTTPClientError/unauthorized`` carrying the
/// response, so read the field from the error:
///
/// ```swift
/// do {
///     return try await client.get(url).execute()
/// } catch let error as HTTPClientError where error == .unauthorized {
///     let challenges = try error.response?.headerFields.value(WWWAuthenticate.self)?.challenges ?? []
///     let bearer = challenges.first { $0.scheme.lowercased() == "bearer" }
///     throw SignInRequired(expired: bearer?[parameter: "error"] == "invalid_token")
/// }
/// ```
///
/// Equality compares the challenges in order.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// ``HTTPFieldValue`` describes.
public struct WWWAuthenticate: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The challenges, in the order they were written.
    public let challenges: [Challenge]

    /// A `WWW-Authenticate` value of `challenges`, sent in order.
    ///
    /// - Parameter challenges: The challenges. A server answering 401 sends at least one
    ///   (RFC 9110 §11.6.1); an empty list sends an empty field value, which the list grammar
    ///   allows.
    public init(_ challenges: [Challenge]) {
        self.challenges = challenges
    }
}

extension WWWAuthenticate {
    /// Parses a `WWW-Authenticate` field value, `#challenge` (RFC 9110 §11.6.1), where each
    /// challenge is `auth-scheme [ 1*SP ( token68 / #auth-param ) ]` (§11.3).
    ///
    /// The list is read as RFC 9110 §5.6.1.2 has a recipient read one: elements separated by
    /// commas, with optional spaces and tabs around each, and empty elements skipped. A field on
    /// more than one line, joined with a comma, reads as one list, and a value with no challenges,
    /// such as an empty one, is the empty list.
    ///
    /// A challenge's parameters are separated by commas too, so a comma can end a parameter or a
    /// challenge, as §11.6.1 warns. The grammar settles it, one list element at a time:
    ///
    /// - An element that starts `name=`, with optional whitespace (BWS) before the `=`, is a
    ///   parameter of the challenge before it. So `Basic realm="a", Bearer realm="b",
    ///   error="invalid_token"` is two challenges, the second with two parameters.
    /// - Any other element starts a challenge: a scheme, a token read in any case (§11.1), then
    ///   one or more spaces and a token68 or its first parameter, or nothing.
    /// - A token68 is the whole element, such as `Negotiate YIIBhQYGKwYBBQUCoIIBeTCCAXWg==`, so a
    ///   challenge with one takes no parameters, and neither does a scheme followed directly by a
    ///   comma. A parameter after either, or before the first challenge, throws.
    /// - A parameter's value is a token or a quoted-string (§11.2), the latter read without its
    ///   quotes and each quoted-pair read as the character after the backslash.
    /// - A parameter given twice in one challenge throws, its names compared case-insensitively,
    ///   as RFC 9110 §11.2 allows each name only once per challenge. Throwing rather than keeping
    ///   the first means a duplicated `realm` or `error` can't be read two ways.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedAuthentication`` when `fieldValue` breaks the grammar: a scheme or a
    ///   parameter name that is not a token, a tab where a space must follow the scheme, an `=`
    ///   with no value after it, an unterminated quoted-string, a backslash at its end or before a
    ///   control character, a parameter where none may be, a parameter given twice in one
    ///   challenge, or two elements with no comma between them.
    /// - Complexity: O(*n* + *k*), where *n* is the length of `fieldValue` in UTF-8 and *k* the
    ///   number of parameters.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedAuthentication) {
        self.init(try [Challenge](parsing: fieldValue))
    }

    /// The value as it is sent: the challenges in order, separated by a comma and a space, the
    /// form RFC 9110 §5.6.1.1 has a sender generate.
    ///
    /// Each challenge is its scheme, then a space and its token68, or a space and its parameters
    /// separated by a comma and a space. A parameter's value is sent as a token when it is one and
    /// as a quoted-string otherwise, and a `realm` always as a quoted-string (§11.5). RFC 9110
    /// §11.6.1 notes that some user agents don't read more than one challenge on a field line, so
    /// a server that sends this to them sends one challenge per value.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        challenges.listFieldValue
    }

    /// `WWW-Authenticate`.
    public static var fieldName: HTTPField.Name { .wwwAuthenticate }
}

extension WWWAuthenticate: ISOLatin1FlaggedFieldValue {}
