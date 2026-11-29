import HTTPTypes

/// The value of a `Proxy-Authenticate` response header field (RFC 9110 §11.7.1): the challenges a
/// proxy accepts credentials for, in the order it sent them.
///
/// It has the grammar of ``WWWAuthenticate`` and is read the same way (§11.7.1 points to
/// §11.6.1's parsing). A 407 Proxy Authentication Required carries one, and throws
/// ``HTTPClientError/proxyAuthenticationRequired`` carrying the response.
///
/// Equality compares the challenges in order.
public struct ProxyAuthenticate: HTTPFieldValue {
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
        var scanner = FieldValueScanner(Array(fieldValue.utf8))
        do {
            self.init(try scanner.challenges())
        } catch {
            throw MalformedAuthentication()
        }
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
