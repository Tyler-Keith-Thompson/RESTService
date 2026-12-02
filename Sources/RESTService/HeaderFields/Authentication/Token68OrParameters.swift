internal import Parsing

// Named after the grammar's alternative `( token68 / #auth-param )` (RFC 9110 §11.3, §11.4),
// which has no rule name of its own. §11.2 calls it the scheme's "additional information", but
// a type named for that reads as the Authentication-Info field, which `AuthenticationInfo` is.

/// What follows an auth-scheme in a challenge or in credentials (RFC 9110 §11.2): a single
/// token68, or a list of auth-params, which is empty for a scheme sent alone.
///
/// ``Challenge`` and ``Credentials`` share it and read it the same way; it stays internal so each
/// can describe itself in its own terms (credentials redact it).
enum Token68OrParameters: Hashable, Sendable {
    /// A token68, such as a Bearer token or Basic's base64 user-pass.
    case token68(String)
    /// Auth-params in the order they were written, no two with the same name.
    case parameters([AuthenticationParameter])

    /// What follows a scheme for `token68`, which the caller has not checked, or throws when
    /// `token68` is not one.
    static func token68(checking token68: String) throws(MalformedAuthentication) -> Self {
        guard token68.utf8.isToken68 else { throw MalformedAuthentication() }
        return .token68(token68)
    }

    /// What follows a scheme for `parameters`, or throws when two have the same name, compared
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

    /// `scheme` followed by the token68 or parameters as they are sent: a space and the token68,
    /// or a space and the parameters separated by a comma and a space (RFC 9110 §5.6.1.1), or the
    /// scheme alone when there are none. A parameter whose name, lowercased, is one of
    /// `alwaysQuoted` is sent as a quoted-string even when its value is a token.
    func fieldValue(scheme: String, alwaysQuoted: Set<String> = []) -> String {
        switch self {
        case .token68(let token68): "\(scheme) \(token68)"
        case .parameters(let parameters) where parameters.isEmpty: scheme
        case .parameters(let parameters): "\(scheme) \(parameters.listFieldValue(alwaysQuoted: alwaysQuoted))"
        }
    }
}

/// What follows an auth-scheme up to the end of its first list element, and whether the
/// auth-params that follow it belong to it, as they do unless it is a token68 or the scheme had no
/// space after it.
struct Token68OrParametersStart {
    let token68OrParameters: Token68OrParameters
    let takesParameters: Bool
}

extension Token68OrParametersStart {
    /// Reads what follows an auth-scheme up to the end of its first list element: nothing, when no
    /// space follows the scheme; a token68, when one runs to the element's end; or else the first
    /// auth-param, if the element holds one.
    static func parser() -> some Parser<Substring.UTF8View, Token68OrParametersStart> {
        // auth-scheme [ 1*SP ( token68 / #auth-param ) ] (RFC 9110 §11.3, §11.4). The first
        // alternative needs a space and the second reads nothing, so they never overlap.
        OneOf {
            Parse {
                // 1*SP: the separator is spaces only, unlike OWS.
                Skip { Prefix(1...) { (byte: UInt8) in byte == 0x20 } }
                // A token68 and an auth-param never both fit an element, as an auth-param's `=`
                // is followed by a value and a token68's `=` only by more `=` or the element's
                // end. The token68 is tried first and gives way at its first byte past the
                // element, so the bytes it read are read again at most once.
                OneOf {
                    Parse { (token68: String) in Token68OrParametersStart(token68OrParameters: .token68(token68), takesParameters: false) } with: {
                        Token68()
                        Peek {
                            OptionalWhitespace()
                            OneOf {
                                End<Substring.UTF8View>()
                                ",".utf8
                            }
                        }
                    }
                    Optionally { AuthenticationParameter.parser() }
                        .map { Token68OrParametersStart(token68OrParameters: .parameters($0.map { [$0] } ?? []), takesParameters: true) }
                }
            }
            Always<Substring.UTF8View, Token68OrParametersStart>(Token68OrParametersStart(token68OrParameters: .parameters([]), takesParameters: false))
        }
    }
}
