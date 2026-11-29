import HTTPTypes

/// The value of a `Proxy-Authorization` request header field (RFC 9110 §11.7.2): the credentials
/// a client authenticates itself to a proxy with.
///
/// It has the grammar of ``Authorization`` and is read the same way. A proxy that refuses the
/// credentials answers 407 Proxy Authentication Required, which throws
/// ``HTTPClientError/proxyAuthenticationRequired`` carrying the response, whose
/// ``ProxyAuthenticate`` field says what it accepts.
///
/// Its description, like that of its ``Credentials``, names the scheme alone.
public struct ProxyAuthorization: HTTPFieldValue {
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
    /// - Throws: ``MalformedAuthentication`` when `fieldValue` does not follow the grammar.
    /// - Complexity: O(*n* + *k*), where *n* is the length of `fieldValue` in UTF-8 and *k* the
    ///   number of parameters.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedAuthentication) {
        var scanner = FieldValueScanner(Array(fieldValue.utf8))
        do {
            self.init(try scanner.credentials())
        } catch {
            throw MalformedAuthentication()
        }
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
