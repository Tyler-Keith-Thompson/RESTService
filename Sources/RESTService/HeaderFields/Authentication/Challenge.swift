internal import Parsing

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
    let token68OrParameters: Token68OrParameters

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
        self.init(uncheckedScheme: scheme, token68OrParameters: try .token68(checking: token68))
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
        self.init(uncheckedScheme: scheme, token68OrParameters: try .parameters(checking: parameters))
    }

    /// A challenge whose parts the caller has already checked.
    init(uncheckedScheme scheme: String, token68OrParameters: Token68OrParameters) {
        self.scheme = scheme
        self.token68OrParameters = token68OrParameters
    }

    /// The token68 after the scheme, or `nil` when the challenge holds parameters or nothing.
    public var token68: String? { token68OrParameters.token68 }

    /// The auth-params after the scheme, in the order they were written, no two with the same
    /// name; empty for a token68 or a scheme alone.
    public var parameters: [AuthenticationParameter] { token68OrParameters.parameters }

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
        lhs.scheme.asciiLowercased == rhs.scheme.asciiLowercased && lhs.token68OrParameters == rhs.token68OrParameters
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(scheme.asciiLowercased)
        hasher.combine(token68OrParameters)
    }

    /// The challenge as it is sent: the scheme, then a space and the token68 or the parameters
    /// separated by a comma and a space.
    var fieldValue: String {
        token68OrParameters.fieldValue(scheme: scheme)
    }
}

extension [Challenge] {
    /// The challenges as a list field value, separated by a comma and a space, the form RFC 9110
    /// §5.6.1.1 has a sender generate; empty for none.
    var listFieldValue: String {
        map(\.fieldValue).joined(separator: ", ")
    }
}

extension [Challenge] {
    /// Parses `#challenge` (RFC 9110 §11.6.1) in the recipient's list form (§5.6.1.2), with OWS
    /// around it.
    ///
    /// A challenge's own `#auth-param` list uses commas too, so a comma may end a parameter or a
    /// challenge. The grammar decides which, reading one list element at a time: an element that
    /// is `token BWS "="` is a parameter of the challenge before it, and any other element starts a
    /// challenge, as an auth-scheme is a token followed by a space, a comma or the end. A parameter
    /// whose challenge takes none (a token68, or a scheme with no space after it) breaks the
    /// grammar, and so does one before the first challenge.
    ///
    /// - Throws: ``MalformedAuthentication`` when `fieldValue` breaks the grammar or a challenge
    ///   names a parameter twice.
    init(parsing fieldValue: String) throws(MalformedAuthentication) {
        let elements: [ChallengeListElement]
        do {
            elements = try ChallengeListElement.listParser().parse(fieldValue)
        } catch {
            throw MalformedAuthentication()
        }
        var challenges: [Challenge] = []
        // The challenge being read: its scheme, what it holds so far, and whether a parameter may
        // still join it.
        var scheme: String?
        var token68: String?
        var parameters: [AuthenticationParameter] = []
        var takesParameters = false
        func finish() throws(MalformedAuthentication) {
            guard let scheme else { return }
            guard parameters.hasDistinctNames else { throw MalformedAuthentication() }
            challenges.append(Challenge(uncheckedScheme: scheme, token68OrParameters: token68.map { .token68($0) } ?? .parameters(parameters)))
        }
        for element in elements {
            switch element {
            case .parameter(let parameter):
                guard takesParameters else { throw MalformedAuthentication() }
                parameters.append(parameter)
            case .challenge(let newScheme, let start):
                try finish()
                scheme = newScheme
                token68 = start.token68OrParameters.token68
                parameters = start.token68OrParameters.parameters
                takesParameters = start.takesParameters
            }
        }
        try finish()
        self = challenges
    }
}

/// An element of a `#challenge` list: an auth-param of the challenge before it, or the start of a
/// challenge.
private enum ChallengeListElement {
    case parameter(AuthenticationParameter)
    case challenge(scheme: String, start: Token68OrParametersStart)

    /// Reads the list's elements, empty ones skipped, with OWS around the list.
    static func listParser() -> some Parser<Substring.UTF8View, [ChallengeListElement]> {
        CommaSeparatedList { Element() }
    }
}

extension ChallengeListElement {
    /// Reads one element of a `#challenge` list: an auth-param, or the start of a challenge.
    fileprivate struct Element: Parser {
        // An element that starts `token BWS "="` is an auth-param, and any other starts a
        // challenge. This reads the token and looks for the `=` to choose, rather than trying the
        // auth-param first, which would throw and catch a parsing error for every challenge: on
        // Linux each throw costs microseconds a byte test doesn't. Should the rest of an
        // auth-param fail to read, reading it as a challenge would fail too: its scheme would be
        // followed by an `=` where the list needs a comma or the end.
        func parse(_ input: inout Substring.UTF8View) throws -> ChallengeListElement {
            var rest = input
            _ = try Token().parse(&rest)
            try OptionalWhitespace().parse(&rest)
            if rest.first == UInt8(ascii: "=") {
                return .parameter(try AuthenticationParameter.parser().parse(&input))
            }
            // challenge = auth-scheme [ 1*SP ( token68 / #auth-param ) ] (RFC 9110 §11.3).
            let scheme = try Token().parse(&input)
            return .challenge(scheme: scheme, start: try Token68OrParametersStart.parser().parse(&input))
        }
    }
}
