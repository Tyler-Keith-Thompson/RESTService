/// What follows an auth-scheme in a challenge or in credentials (RFC 9110 §11.2): a single
/// token68, or a list of auth-params, which is empty for a scheme sent alone.
///
/// ``Challenge`` and ``Credentials`` share it and read it the same way; it stays internal so each
/// can describe itself in its own terms (credentials redact it).
enum AuthenticationInformation: Hashable, Sendable {
    /// A token68, such as a Bearer token or Basic's base64 user-pass.
    case token68(String)
    /// Auth-params in the order they were written, no two with the same name.
    case parameters([AuthenticationParameter])

    /// The information after a scheme the caller has checked, for `token68`, or throws when
    /// `token68` is not one.
    static func token68(checking token68: String) throws(MalformedAuthentication) -> Self {
        guard token68.utf8.isToken68 else { throw MalformedAuthentication() }
        return .token68(token68)
    }

    /// The information for `parameters`, or throws when two have the same name, compared
    /// case-insensitively (RFC 9110 §11.2).
    static func parameters(checking parameters: [AuthenticationParameter]) throws(MalformedAuthentication) -> Self {
        guard parameters.hasDistinctNames else { throw MalformedAuthentication() }
        return .parameters(parameters)
    }

    /// The token68, or `nil` for parameters.
    var token68: String? {
        guard case .token68(let token68) = self else { return nil }
        return token68
    }

    /// The parameters, or none for a token68.
    var parameters: [AuthenticationParameter] {
        guard case .parameters(let parameters) = self else { return [] }
        return parameters
    }

    /// `scheme` followed by the information as it is sent: a space and the token68, or a space
    /// and the parameters separated by a comma and a space (RFC 9110 §5.6.1.1), or the scheme
    /// alone when there are none.
    func fieldValue(scheme: String) -> String {
        switch self {
        case .token68(let token68): "\(scheme) \(token68)"
        case .parameters(let parameters) where parameters.isEmpty: scheme
        case .parameters(let parameters): "\(scheme) \(parameters.map(\.fieldValue).joined(separator: ", "))"
        }
    }
}

extension String.UTF8View {
    /// Whether the text is a token68 (RFC 9110 §11.2): one or more letters, digits, `-`, `.`,
    /// `_`, `~`, `+` or `/`, then any number of `=`. RFC 6750 §2.1's b64token is the same rule.
    var isToken68: Bool {
        guard let first, first.isToken68Character else { return false }
        let padding = reversed().prefix { $0 == .equals }.count
        return dropLast(padding).allSatisfy(\.isToken68Character)
    }
}

extension UInt8 {
    fileprivate static let equals: UInt8 = 0x3D

    /// Whether a token68 can hold the byte before its padding: a letter, a digit, or one of
    /// `-._~+/` (RFC 9110 §11.2).
    var isToken68Character: Bool {
        switch self {
        case 0x30 ... 0x39, 0x41 ... 0x5A, 0x61 ... 0x7A: true
        case 0x2B, 0x2D, 0x2E, 0x2F, 0x5F, 0x7E: true
        default: false
        }
    }
}
