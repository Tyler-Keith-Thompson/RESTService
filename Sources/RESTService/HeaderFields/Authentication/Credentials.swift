import Foundation
internal import Parsing

/// A client's credentials (RFC 9110 §11.4): an authentication scheme, then a token68 or a list of
/// auth-params, as an ``Authorization`` or ``ProxyAuthorization`` field sends them.
///
/// ``bearer(_:)`` and ``basic(userID:password:)`` build the two schemes most services use, and
/// ``init(scheme:token68:)`` and ``init(scheme:parameters:)`` any other:
///
/// ```swift
/// request.headerFields.setValue(Authorization(try .bearer(token)))
/// ```
///
/// A value's ``description``, its `debugDescription` and its mirror name only the scheme, so a
/// log line or `dump` that prints one doesn't leak the token or password. ``token68``,
/// ``parameters`` and ``Authorization/fieldValue`` hold them, as they are what the field sends.
///
/// Equality follows RFC 9110 §11: the scheme compares case-insensitively (§11.1), so `bearer` is
/// `Bearer`, parameter names do too (§11.2), and a token68 and parameter values compare exactly.
/// Parameters compare in order.
public struct Credentials: Hashable, Sendable {
    /// The authentication scheme, a token, as it was written, such as `Bearer`.
    public let scheme: String
    /// The token68 or the parameters after the scheme.
    let token68OrParameters: Token68OrParameters

    /// Credentials of `scheme` followed by `token68`, such as `Bearer mF_9.B5f-4.1JqM`.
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
        self.init(uncheckedScheme: scheme, token68OrParameters: try .token68(checking: token68))
    }

    /// Credentials of `scheme` followed by `parameters`, such as RFC 7616's Digest; the scheme
    /// alone when there are none.
    ///
    /// - Parameters:
    ///   - scheme: The authentication scheme, a token (RFC 9110 §5.6.2).
    ///   - parameters: The auth-params, in the order they are sent; none by default.
    /// - Throws: ``MalformedAuthentication`` when `scheme` is not a token, or two parameters have
    ///   the same name, compared case-insensitively. RFC 9110 §11.2 allows each name once per
    ///   challenge, and credentials are held to the same rule.
    /// - Complexity: O(*n* + *k*), where *n* is the length of `scheme` in UTF-8 and *k* the number
    ///   of parameters.
    public init(scheme: String, parameters: [AuthenticationParameter] = []) throws(MalformedAuthentication) {
        guard scheme.utf8.isToken else { throw MalformedAuthentication() }
        self.init(uncheckedScheme: scheme, token68OrParameters: try .parameters(checking: parameters))
    }

    /// Credentials whose parts the caller has already checked.
    init(uncheckedScheme scheme: String, token68OrParameters: Token68OrParameters) {
        self.scheme = scheme
        self.token68OrParameters = token68OrParameters
    }

    /// The token68 after the scheme, such as a Bearer token, or `nil` when the credentials hold
    /// parameters or nothing.
    public var token68: String? { token68OrParameters.token68 }

    /// The auth-params after the scheme, in the order they were written; empty for a token68 or
    /// a scheme alone.
    public var parameters: [AuthenticationParameter] { token68OrParameters.parameters }

    /// Bearer credentials carrying an OAuth 2.0 access token, `Bearer <token>` (RFC 6750 §2.1).
    ///
    /// ```swift
    /// request.headerFields.setValue(Authorization(try .bearer(accessToken)))
    /// ```
    ///
    /// - Parameter token: The access token, a b64token: one or more letters, digits, `-`, `.`,
    ///   `_`, `~`, `+` or `/`, then any number of `=` (RFC 6750 §2.1, the same rule as RFC 9110
    ///   §11.2's token68).
    /// - Returns: The credentials, whose scheme is `Bearer` and token68 is `token`.
    /// - Throws: ``MalformedAuthentication`` when `token` is not a b64token, such as an empty one
    ///   or one holding a space.
    /// - Complexity: O(*n*), where *n* is the length of `token` in UTF-8.
    public static func bearer(_ token: String) throws(MalformedAuthentication) -> Credentials {
        try Credentials(scheme: "Bearer", token68: token)
    }

    /// Basic credentials for `userID` and `password` (RFC 7617 §2): their user-pass,
    /// `user-id ":" password`, in UTF-8, encoded in base64 (RFC 4648 §4).
    ///
    /// Each is converted to Unicode Normalization Form C before it is encoded, which is what a
    /// server asking for `charset="UTF-8"` expects (RFC 7617 §2.1). RFC 7617 leaves the encoding
    /// undefined otherwise, and UTF-8 is its only defined one, so it is used for every server.
    ///
    /// ```swift
    /// request.headerFields.setValue(Authorization(try .basic(userID: "Aladdin", password: "open sesame")))
    /// ```
    ///
    /// - Parameters:
    ///   - userID: The user-id, which may be empty.
    ///   - password: The password, which may be empty and may hold colons.
    /// - Returns: The credentials, whose scheme is `Basic` and token68 the encoded user-pass.
    /// - Throws: ``MalformedAuthentication`` when `userID` holds a colon, which RFC 7617 §2 makes
    ///   invalid as the first colon ends the user-id, or either holds a control character
    ///   (U+0000 through U+001F, or U+007F), which §2 forbids.
    /// - Complexity: O(*n*), where *n* is the length of `userID` and `password`.
    public static func basic(userID: String, password: String) throws(MalformedAuthentication) -> Credentials {
        let userID = userID.precomposedStringWithCanonicalMapping
        let password = password.precomposedStringWithCanonicalMapping
        guard !userID.utf8.contains(.colon), !userID.utf8.containsControlCharacter, !password.utf8.containsControlCharacter else {
            throw MalformedAuthentication()
        }
        let token68 = Data("\(userID):\(password)".utf8).base64EncodedString()
        return Credentials(uncheckedScheme: "Basic", token68OrParameters: .token68(token68))
    }

    /// The user-id and password of Basic credentials, decoded from their token68, or `nil` when
    /// the scheme is not Basic.
    ///
    /// The scheme compares case-insensitively. The token68 is decoded from base64 (RFC 4648 §4)
    /// and read as UTF-8, and the user-id ends at its first colon (RFC 7617 §2).
    ///
    /// - Throws: ``MalformedAuthentication`` when the scheme is Basic but the credentials hold
    ///   parameters or nothing, the token68 is not base64, its bytes are not UTF-8, they hold no
    ///   colon, or the user-id or password holds a control character.
    /// - Complexity: O(*n*), where *n* is the length of the token68.
    public var userPass: UserPass? {
        get throws(MalformedAuthentication) {
            guard scheme.asciiLowercased == "basic" else { return nil }
            guard
                let token68,
                let decoded = Data(base64Encoded: token68),
                let userPass = String(bytes: decoded, encoding: .utf8),
                let colon = userPass.firstIndex(of: ":")
            else { throw MalformedAuthentication() }
            let userID = String(userPass[..<colon])
            let password = String(userPass[userPass.index(after: colon)...])
            guard !userID.utf8.containsControlCharacter, !password.utf8.containsControlCharacter else { throw MalformedAuthentication() }
            return UserPass(userID: userID, password: password)
        }
    }
}

extension Credentials {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.scheme.asciiLowercased == rhs.scheme.asciiLowercased && lhs.token68OrParameters == rhs.token68OrParameters
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(scheme.asciiLowercased)
        hasher.combine(token68OrParameters)
    }

    /// The credentials as they are sent: the scheme, then a space and the token68 or the
    /// parameters separated by a comma and a space. Digest's username, realm, nonce, uri,
    /// response, cnonce and opaque are always quoted, as RFC 7616 §3.4 has a sender do.
    var fieldValue: String {
        token68OrParameters.fieldValue(scheme: scheme, alwaysQuoted: alwaysQuotedParameterNames)
    }
}

extension Credentials {
    /// The parameter names this scheme's credentials always send as quoted-strings.
    fileprivate var alwaysQuotedParameterNames: Set<String> {
        // RFC 7616 §3.4: "For historical reasons, a sender MUST only generate the quoted string
        // syntax for the following parameters: username, realm, nonce, uri, response, cnonce,
        // and opaque." Its twin, "MUST NOT generate the quoted string syntax for the following
        // parameters: algorithm, qop, and nc", holds already: a token value is sent bare.
        scheme.asciiLowercased == "digest"
            ? ["username", "realm", "nonce", "uri", "response", "cnonce", "opaque"]
            : []
    }
}

// Credentials are secrets, and a value printed into a log, a crash report or a test failure ends
// up where secrets shouldn't. So every way Swift prints a value (`description`, `debugDescription`,
// and the mirror `dump` and the default printing of a type holding one read) names the scheme
// alone; the token68 and parameters are reached only by asking for them.
extension Credentials: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// The scheme, followed by `<redacted>` when the credentials hold anything after it, such as
    /// `Bearer <redacted>`.
    public var description: String {
        token68OrParameters == .parameters([]) ? scheme : "\(scheme) <redacted>"
    }

    /// The same as ``description``, redacting everything after the scheme.
    public var debugDescription: String { description }

    /// A mirror holding the scheme alone.
    public var customMirror: Mirror {
        Mirror(self, children: ["scheme": scheme], displayStyle: .struct)
    }
}

extension UInt8 {
    fileprivate static let colon: UInt8 = 0x3A
}

extension String.UTF8View {
    /// Whether the text holds a CTL (RFC 5234 Appendix B.1): a byte below 0x20, or 0x7F.
    fileprivate var containsControlCharacter: Bool {
        contains { $0 < 0x20 || $0 == 0x7F }
    }
}

extension Credentials {
    /// Parses `credentials` (RFC 9110 §11.4), `auth-scheme [ 1*SP ( token68 / #auth-param ) ]`,
    /// with OWS around it.
    ///
    /// The `#auth-param` list is read in the recipient's form (§5.6.1.2), so empty elements are
    /// skipped; a token68, or a scheme with no space after it, takes no list.
    ///
    /// - Throws: ``MalformedAuthentication`` when `fieldValue` breaks the grammar or names a
    ///   parameter twice.
    init(parsing fieldValue: String) throws(MalformedAuthentication) {
        let credentials: Credentials
        do {
            credentials = try Self.parser().parse(fieldValue)
        } catch {
            throw MalformedAuthentication()
        }
        guard credentials.token68OrParameters.parameters.hasDistinctNames else { throw MalformedAuthentication() }
        self = credentials
    }

    /// Reads credentials with OWS around them, without checking that the parameters' names are
    /// distinct.
    private static func parser() -> some Parser<Substring.UTF8View, Credentials> {
        Parse { (scheme: String, token68OrParameters: Token68OrParameters) in
            Credentials(uncheckedScheme: scheme, token68OrParameters: token68OrParameters)
        } with: {
            OptionalWhitespace()
            Token()
            Token68OrParametersStart.parser().flatMap { start in
                if start.takesParameters {
                    // The rest of the #auth-param list the first element began.
                    Many(into: start.token68OrParameters.parameters) { (parameters: inout [AuthenticationParameter], parameter: AuthenticationParameter?) in
                        if let parameter { parameters.append(parameter) }
                    } element: {
                        OptionalWhitespace()
                        ",".utf8
                        OptionalWhitespace()
                        // An empty element reads as nil without a thrown failure.
                        OptionalAuthenticationParameter()
                    }
                    .map { Token68OrParameters.parameters($0) }
                } else {
                    Always<Substring.UTF8View, Token68OrParameters>(start.token68OrParameters)
                }
            }
            OptionalWhitespace()
        }
    }
}
