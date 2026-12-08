internal import Parsing

/// An authentication parameter, an auth-param (RFC 9110 §11.2): a name and its value, such as
/// `realm="example"` in a challenge.
///
/// Equality follows RFC 9110 §11.2: names compare case-insensitively, and values compare exactly,
/// as only a scheme's definition can say its values are case-insensitive.
public struct AuthenticationParameter: Hashable, Sendable {
    /// The parameter's name, a token, as it was written.
    public let name: String
    /// The parameter's value, without the quotes and backslashes a quoted-string sends it with
    /// (RFC 9110 §5.6.4).
    public let value: String

    /// A parameter named `name` with `value`.
    ///
    /// Any value can be sent: one that is not a token is quoted when the parameter is serialized,
    /// its `"` and `\` escaped. A `realm` is always quoted, as RFC 9110 §11.5 has a sender do, and
    /// so are Digest credentials' username, nonce, uri, response, cnonce and opaque, as RFC 7616
    /// §3.4 does.
    ///
    /// - Parameters:
    ///   - name: The name, a token (RFC 9110 §5.6.2).
    ///   - value: The value. It may be empty, and may hold any character but the controls a
    ///     quoted-string can't carry: everything below a space except a horizontal tab, and DEL
    ///     (RFC 9110 §5.6.4).
    /// - Throws: ``MalformedAuthentication`` when `name` is not a token or `value` holds a control
    ///   character a quoted-string can't carry.
    /// - Complexity: O(*n*), where *n* is the length of `name` and `value` in UTF-8.
    public init(name: String, value: String) throws(MalformedAuthentication) {
        guard name.utf8.isToken, value.utf8.allSatisfy(\.isQuotable) else { throw MalformedAuthentication() }
        self.init(uncheckedName: name, value: value)
    }

    /// A parameter whose name and value the caller has already checked.
    init(uncheckedName name: String, value: String) {
        self.name = name
        self.value = value
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.name.asciiLowercased == rhs.name.asciiLowercased && lhs.value.utf8.elementsEqual(rhs.value.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name.asciiLowercased)
        hasher.combine(value.utf8.count)
        for byte in value.utf8 { hasher.combine(byte) }
    }
}

extension AuthenticationParameter {
    /// The parameter as it is sent: `name=value`, the value quoted when it is not a token, when the
    /// name is `realm`, whose value RFC 9110 §11.5 has a sender send only as a quoted-string, or
    /// when the name, lowercased, is one of `alwaysQuoted`.
    func fieldValue(alwaysQuoted: Set<String>) -> String {
        let lowercasedName = name.asciiLowercased
        let isQuoted = lowercasedName == "realm" || alwaysQuoted.contains(lowercasedName)
        return "\(name)=\(isQuoted ? value.quotedString : value.tokenOrQuotedString)"
    }
}

extension [AuthenticationParameter] {
    /// Whether no two parameters have the same name, compared case-insensitively, as RFC 9110
    /// §11.2 requires of a challenge's.
    var hasDistinctNames: Bool {
        Set(map(\.name.asciiLowercased)).count == count
    }

    /// The value of the parameter named `name`, compared case-insensitively, or `nil` when there
    /// is none.
    func value(named name: String) -> String? {
        let name = name.asciiLowercased
        return first { $0.name.asciiLowercased == name }?.value
    }

    /// The parameters as a list field value, separated by a comma and a space, the form RFC 9110
    /// §5.6.1.1 has a sender generate; empty for none. A parameter whose name, lowercased, is one
    /// of `alwaysQuoted` is sent as a quoted-string even when its value is a token.
    func listFieldValue(alwaysQuoted: Set<String> = []) -> String {
        map { $0.fieldValue(alwaysQuoted: alwaysQuoted) }.joined(separator: ", ")
    }
}

extension [AuthenticationParameter] {
    /// Parses `#auth-param` (RFC 9110 §11.6.3, §11.7.3) in the recipient's list form (§5.6.1.2),
    /// with OWS around it.
    ///
    /// - Throws: ``MalformedAuthentication`` when `fieldValue` breaks the grammar or names a
    ///   parameter twice, compared case-insensitively.
    init(parsing fieldValue: String) throws(MalformedAuthentication) {
        let parameters: [AuthenticationParameter]
        do {
            // Authentication-Info = #auth-param (RFC 9110 §11.6.3), and
            // Proxy-Authentication-Info = #auth-param (§11.7.3). Every element is an auth-param,
            // which starts with a token character, as CommaSeparatedList needs. An element that
            // fails ends the list, and the End that the String overload of `parse` adds throws.
            parameters = try CommaSeparatedList { AuthenticationParameter.parser() }.parse(fieldValue)
        } catch {
            throw MalformedAuthentication()
        }
        guard parameters.hasDistinctNames else { throw MalformedAuthentication() }
        self = parameters
    }
}

extension AuthenticationParameter {
    /// Reads an auth-param, a quoted-string value without its quotes and each quoted-pair read as
    /// the byte after the backslash.
    static func parser() -> some Parser<Substring.UTF8View, AuthenticationParameter> {
        // auth-param = token BWS "=" BWS ( token / quoted-string ) (RFC 9110 §11.2).
        Parse { (name: String, value: String) in AuthenticationParameter(uncheckedName: name, value: value) } with: {
            Token()
            OptionalWhitespace()
            "=".utf8
            OptionalWhitespace()
            TokenOrQuotedString().map(\.text)
        }
    }
}

/// Reads `[ auth-param ]`: an auth-param when a token character, which every auth-param starts
/// with, comes next, and nothing otherwise.
///
/// An auth-param that starts but fails throws, where an `Optionally` would read nothing: in the
/// lists that read it, a token character can't follow an element, so the field fails either way.
struct OptionalAuthenticationParameter: Parser {
    // This looks at the next byte rather than trying the auth-param in an `Optionally`, which
    // throws and catches a parsing error for every empty list element: on Linux each throw costs
    // microseconds a byte test doesn't.
    func parse(_ input: inout Substring.UTF8View) throws -> AuthenticationParameter? {
        guard let byte = input.first, byte.isTokenCharacter else { return nil }
        return try AuthenticationParameter.parser().parse(&input)
    }
}
