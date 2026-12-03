import HTTPTypes

/// The value of a `Proxy-Authenticate` response header field (RFC 9110 §11.7.1): the challenges a
/// proxy accepts credentials for, in the order it sent them.
///
/// It has the grammar of ``WWWAuthenticate`` and is read the same way (§11.7.1 points to
/// §11.6.1's parsing). A 407 Proxy Authentication Required carries one, and throws
/// ``HTTPClientError/proxyAuthenticationRequired`` carrying the response.
///
/// Equality compares the challenges in order.
///
/// Read from a field whose bytes aren't all UTF-8, a value holds its text as ISO-8859-1, compares
/// unequal to the same text read from UTF-8, and is sent as the bytes it was read from, as
/// ``HTTPFieldValue`` describes.
public struct ProxyAuthenticate: HTTPFieldValue {
    /// Whether the value was read as ISO-8859-1 text from a field whose bytes aren't all UTF-8;
    /// only `init(isoLatin1FieldValue:context:)` sets it.
    var isISOLatin1 = false

    /// The challenges, in the order they were written.
    public let challenges: [Challenge]

    /// A `Proxy-Authenticate` value of `challenges`, sent in order.
    ///
    /// - Parameter challenges: The challenges. An empty list sends an empty field value, which
    ///   the list grammar allows.
    public init(_ challenges: [Challenge]) {
        self.challenges = challenges
    }
}

extension ProxyAuthenticate {
    /// Parses a `Proxy-Authenticate` field value, `#challenge` (RFC 9110 §11.7.1), as
    /// ``WWWAuthenticate/init(_:context:)`` does.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedAuthentication`` when `fieldValue` breaks the grammar.
    /// - Complexity: O(*n* + *k*), where *n* is the length of `fieldValue` in UTF-8 and *k* the
    ///   number of parameters.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedAuthentication) {
        self.init(try [Challenge](parsing: fieldValue))
    }

    /// The value as it is sent, as ``WWWAuthenticate/fieldValue`` is.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        challenges.listFieldValue
    }

    /// `Proxy-Authenticate`.
    public static var fieldName: HTTPField.Name { .proxyAuthenticate }
}

extension ProxyAuthenticate: ISOLatin1FlaggedFieldValue {}
