/// An authentication challenge (RFC 9110 §11.3): an authentication scheme, then a token68 or a
/// list of auth-params, as a ``WWWAuthenticate`` or ``ProxyAuthenticate`` field sends it, such as
/// `Bearer realm="example", error="invalid_token"`.
///
/// Read a parameter by name with ``subscript(parameter:)``, or the protection space with
/// ``realm``:
///
/// ```swift
/// let challenge = try Challenge(scheme: "Bearer", parameters: [
///     AuthenticationParameter(name: "realm", value: "example"),
///     AuthenticationParameter(name: "error", value: "invalid_token"),
/// ])
/// let error = challenge[parameter: "error"]
/// ```
///
/// Equality follows RFC 9110 §11: the scheme compares case-insensitively (§11.1), parameter names
/// do too (§11.2), and a token68 and parameter values compare exactly. Parameters compare in
/// order.
public struct Challenge: Hashable, Sendable {
    /// The authentication scheme, a token, as it was written, such as `Basic`.
    public let scheme: String
    /// The token68 or the parameters after the scheme.
    let information: AuthenticationInformation

    /// A challenge of `scheme` followed by `token68`.
    ///
    /// - Parameters:
    ///   - scheme: The authentication scheme, a token (RFC 9110 §5.6.2).
    ///   - token68: The token68: one or more letters, digits, `-`, `.`, `_`, `~`, `+` or `/`, then
    ///     any number of `=` (RFC 9110 §11.2).
    /// - Throws: ``MalformedAuthentication`` when `scheme` is not a token or `token68` is not a
    ///   token68.
    /// - Complexity: O(*n*), where *n* is the length of `scheme` and `token68` in UTF-8.
    public init(scheme: String, token68: String) throws(MalformedAuthentication) {
        guard scheme.utf8.isToken else { throw MalformedAuthentication() }
        self.init(uncheckedScheme: scheme, information: try .token68(checking: token68))
    }

    /// A challenge of `scheme` followed by `parameters`; the scheme alone when there are none.
    ///
    /// - Parameters:
    ///   - scheme: The authentication scheme, a token (RFC 9110 §5.6.2).
    ///   - parameters: The auth-params, in the order they are sent; none by default.
    /// - Throws: ``MalformedAuthentication`` when `scheme` is not a token, or two parameters have
    ///   the same name, compared case-insensitively, which RFC 9110 §11.2 forbids in a challenge.
    /// - Complexity: O(*n* + *k*), where *n* is the length of `scheme` in UTF-8 and *k* the number
    ///   of parameters.
    public init(scheme: String, parameters: [AuthenticationParameter] = []) throws(MalformedAuthentication) {
        guard scheme.utf8.isToken else { throw MalformedAuthentication() }
        self.init(uncheckedScheme: scheme, information: try .parameters(checking: parameters))
    }

    /// A challenge whose parts the caller has already checked.
    init(uncheckedScheme scheme: String, information: AuthenticationInformation) {
        self.scheme = scheme
        self.information = information
    }

    /// The token68 after the scheme, or `nil` when the challenge holds parameters or nothing.
    public var token68: String? { information.token68 }

    /// The auth-params after the scheme, in the order they were written, no two with the same
    /// name; empty for a token68 or a scheme alone.
    public var parameters: [AuthenticationParameter] { information.parameters }

    /// The value of the parameter named `name`, compared case-insensitively, or `nil` when the
    /// challenge has none by that name.
    ///
    /// Bearer challenges (RFC 6750 §3) carry `scope`, `error`, `error_description` and
    /// `error_uri`, read with this:
    ///
    /// ```swift
    /// let expired = challenge[parameter: "error"] == "invalid_token"
    /// ```
    ///
    /// - Parameter name: The parameter's name.
    /// - Complexity: O(*k*), where *k* is the number of parameters.
    public subscript(parameter name: String) -> String? {
        parameters.value(named: name)
    }

    /// The `realm` parameter's value, the protection space the challenge applies to (RFC 9110
    /// §11.5), or `nil` when it has none.
    ///
    /// It is a string the server assigns, read as it was sent; RFC 7617 §2 compares realms only
    /// for equality.
    ///
    /// - Complexity: O(*k*), where *k* is the number of parameters.
    public var realm: String? {
        self[parameter: "realm"]
    }
}

extension Challenge {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.scheme.asciiLowercased == rhs.scheme.asciiLowercased && lhs.information == rhs.information
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(scheme.asciiLowercased)
        hasher.combine(information)
    }

    /// The challenge as it is sent: the scheme, then a space and the token68 or the parameters
    /// separated by a comma and a space.
    var fieldValue: String {
        information.fieldValue(scheme: scheme)
    }
}

extension [Challenge] {
    /// The challenges as a list field value, separated by a comma and a space, the form RFC 9110
    /// §5.6.1.1 has a sender generate; empty for none.
    var listFieldValue: String {
        map(\.fieldValue).joined(separator: ", ")
    }
}
