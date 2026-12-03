// WWWAuthenticate, ProxyAuthenticate, Authorization, ProxyAuthorization, AuthenticationInfo,
// ProxyAuthenticationInfo and Basic credentials against a model. Each input is one of six kinds:
// pieces of the grammar strung together (schemes, `=`, quotes, backslashes, commas, whitespace,
// token68 characters, controls and non-ASCII characters), a list of challenges or a list of
// parameters built from a model and spelled in any of the ways RFC 9110 §11 and §5.6.1.2 have a
// recipient accept (any case, either value form, BWS around `=`, OWS and empty elements
// anywhere), either spelling with one to three bytes inserted, replaced or removed, mostly bytes
// the grammar gives meaning to, or a Basic user-id and password.
//
// For any value: `WWWAuthenticate` and `ProxyAuthenticate` parse it exactly when a naive
// reference says it is `#challenge`, to the challenges, schemes, token68s and parameters as
// written, in order, that the reference reads; `Authorization` and `ProxyAuthorization` exactly
// when the reference says it is one `credentials`; `AuthenticationInfo` and
// `ProxyAuthenticationInfo` exactly when the reference says it is `#auth-param` with no name
// twice, to the parameters it reads. A parsed value serializes and parses back to itself, and
// serializes the same way again; a copy taken before that is still equal. For a built list, it
// parses to its model. Every pair of challenges read compares as RFC 9110 §11.1 and §11.2
// say (scheme and names case-insensitive, values and token68s exact, in order), and equal ones hash
// alike. Basic credentials build exactly when the user-id holds no colon and neither holds a
// control character (RFC 7617 §2), and decode back to both; no description of credentials holds
// their token68. Nothing may trap.

import Foundation
import FuzzSupport
import RESTService

@main
enum FuzzAuthentication {
    static func main() {
        runFuzzer(fuzz)
    }

    static let pieces = [
        "Basic", "bearer", "Negotiate", " ", "  ", "\t", ",", ", ", " ,", "realm", "Realm", "=", " = ", "\"", "\\", "\"a\"", "\"a,b\"",
        "\"\\\"\"", "abc", "abc==", "a/b+", "~", "!", "é", "\u{01}", "\u{7F}", "a=", "x=1", "",
    ]
    // Few characters each, so schemes, names and values collide often, in any case.
    static let schemeCharacters: [Character] = Array("aAbB!")
    static let nameCharacters: [Character] = Array("rReE~")
    static let token68Characters: [Character] = Array("aB1-/+")
    static let valueCharacters: [Character] = Array("a=,\" \\\té")
    static let userPassCharacters: [Character] = Array("a:é\u{01} ")
    // Space, tab, `,`, `"`, `=`, `\`, `/`, `a`, `!`, NUL, DEL and a UTF-8 lead byte.
    static let grammarBytes: [UInt8] = [0x20, 0x09, 0x2C, 0x22, 0x3D, 0x5C, 0x2F, 0x61, 0x21, 0x00, 0x7F, 0xC3]

    static func fuzz(_ input: inout FuzzInput) {
        switch input.int(below: 6) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 14)).map { _ in pieces[input.int(below: pieces.count)] }.joined()
            checkAnyValue(fieldValue)
        case 1:
            let model = builtModel(&input)
            let fieldValue = spelled(model, &input)
            let actual = checkAnyValue(fieldValue)
            check(actual.map { $0.map { Reference.Model($0).comparable } == model.map(\.comparable) } ?? false, "\(fieldValue.debugDescription), spelled from \(model), parsed as \(String(describing: actual))")
        case 2:
            checkAnyValue(mutated(spelled(builtModel(&input), &input), &input))
        case 3:
            let model = builtParameters(&input, upTo: 4)
            let fieldValue = spelledParameters(model, &input)
            checkAnyValue(fieldValue)
            let actual = try? AuthenticationInfo(fieldValue)
            check(actual?.parameters.map { Reference.Parameter(name: $0.name.lowercased(), value: $0.value) } == model.map { Reference.Parameter(name: $0.name.lowercased(), value: $0.value) }, "\(fieldValue.debugDescription), spelled from \(model), parsed as \(String(describing: actual))")
        case 4:
            checkAnyValue(mutated(spelledParameters(builtParameters(&input, upTo: 4), &input), &input))
        default:
            checkBasic(&input)
        }
    }

    /// `fieldValue` with one to three bytes inserted, replaced or removed, mostly bytes the grammar
    /// gives meaning to.
    static func mutated(_ fieldValue: String, _ input: inout FuzzInput) -> String {
        var bytes = Array(fieldValue.utf8)
        for _ in 0 ... input.int(below: 3) {
            let position = input.int(below: bytes.count + 1)
            let byte = input.int(below: 4) == 0 ? UInt8(input.byte()) : grammarBytes[input.int(below: grammarBytes.count)]
            switch input.int(below: 3) {
            case 0: bytes.insert(byte, at: position)
            case 1 where position < bytes.count: bytes[position] = byte
            default: if position < bytes.count { bytes.remove(at: position) }
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Checks every property of `fieldValue` against the reference, and returns the challenges
    /// `WWWAuthenticate` read, or `nil` when it threw.
    @discardableResult
    static func checkAnyValue(_ fieldValue: String) -> [Challenge]? {
        // The same value as bytes through HTTPFields, as UTF-8 and with each character from
        // U+0080 through U+00FF as one byte, so it isn't UTF-8 (RFC 9110 §5.5).
        checkFieldBytes(WWWAuthenticate.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(WWWAuthenticate.self, isoLatin1Spelling(fieldValue), context: ())
        checkFieldBytes(ProxyAuthenticate.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(ProxyAuthenticate.self, isoLatin1Spelling(fieldValue), context: ())
        checkFieldBytes(Authorization.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(Authorization.self, isoLatin1Spelling(fieldValue), context: ())
        checkFieldBytes(ProxyAuthorization.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(ProxyAuthorization.self, isoLatin1Spelling(fieldValue), context: ())
        checkFieldBytes(AuthenticationInfo.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(AuthenticationInfo.self, isoLatin1Spelling(fieldValue), context: ())
        checkFieldBytes(ProxyAuthenticationInfo.self, Array(fieldValue.utf8), context: ())
        checkFieldBytes(ProxyAuthenticationInfo.self, isoLatin1Spelling(fieldValue), context: ())
        let expected = Reference.challenges(fieldValue)
        let actual = try? WWWAuthenticate(fieldValue)
        let actualProxy = try? ProxyAuthenticate(fieldValue)
        check(actual.map { $0.challenges.map { Reference.Model($0) } } == expected, "WWWAuthenticate(\(fieldValue.debugDescription)) is \(String(describing: actual)), the reference read \(String(describing: expected))")
        check(actualProxy?.challenges == actual?.challenges, "ProxyAuthenticate(\(fieldValue.debugDescription)) is \(String(describing: actualProxy)), WWWAuthenticate read \(String(describing: actual))")
        if let actual {
            let snapshot = actual
            let reparsed = try? WWWAuthenticate(actual.fieldValue)
            check(reparsed == actual && reparsed?.fieldValue == actual.fieldValue, "\(actual) serialized as \(actual.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
            check(snapshot == actual, "a copy of \(actual) changed")
            for first in actual.challenges {
                for second in actual.challenges {
                    checkComparison(first, second)
                }
            }
        }

        let expectedCredentials = Reference.credentials(fieldValue)
        let actualCredentials = try? Authorization(fieldValue).credentials
        let actualProxyCredentials = try? ProxyAuthorization(fieldValue).credentials
        check(actualCredentials.map { Reference.Model($0) } == expectedCredentials, "Authorization(\(fieldValue.debugDescription)) is \(String(describing: actualCredentials.map { Authorization($0).fieldValue })), the reference read \(String(describing: expectedCredentials))")
        check(actualProxyCredentials == actualCredentials, "ProxyAuthorization(\(fieldValue.debugDescription)) differs from Authorization")
        if let actualCredentials {
            let reparsed = try? Authorization(Authorization(actualCredentials).fieldValue).credentials
            check(reparsed == actualCredentials, "\(Authorization(actualCredentials).fieldValue.debugDescription) parsed back as \(String(describing: reparsed.map { Authorization($0).fieldValue }))")
            checkRedacted(actualCredentials)
        }

        let expectedParameters = Reference.parameters(fieldValue)
        let actualInfo = try? AuthenticationInfo(fieldValue)
        let actualProxyInfo = try? ProxyAuthenticationInfo(fieldValue)
        check(actualInfo.map { $0.parameters.map { Reference.Parameter(name: $0.name, value: $0.value) } } == expectedParameters, "AuthenticationInfo(\(fieldValue.debugDescription)) is \(String(describing: actualInfo)), the reference read \(String(describing: expectedParameters))")
        check(actualProxyInfo?.parameters == actualInfo?.parameters, "ProxyAuthenticationInfo(\(fieldValue.debugDescription)) is \(String(describing: actualProxyInfo)), AuthenticationInfo read \(String(describing: actualInfo))")
        if let actualInfo {
            let snapshot = actualInfo
            let reparsed = try? AuthenticationInfo(actualInfo.fieldValue)
            check(reparsed == actualInfo && reparsed?.fieldValue == actualInfo.fieldValue, "\(actualInfo) serialized as \(actualInfo.fieldValue.debugDescription), which parsed as \(String(describing: reparsed))")
            check((try? AuthenticationInfo(actualInfo.parameters)) == actualInfo, "\(actualInfo)'s parameters don't build it again")
            check(snapshot == actualInfo, "a copy of \(actualInfo) changed")
        }
        return actual?.challenges
    }

    /// Checks equality and the hash of a pair against RFC 9110 §11.1 and §11.2.
    static func checkComparison(_ first: Challenge, _ second: Challenge) {
        let expected = Reference.Model(first).comparable == Reference.Model(second).comparable
        check((first == second) == expected, "\(first) == \(second) is \(first == second)")
        if first == second {
            check(first.hashValue == second.hashValue, "\(first) and \(second) are equal but hash differently")
        }
    }

    /// Checks that no way of printing `credentials` depends on its token68 or parameters: each
    /// prints as credentials of the same scheme holding something else entirely do.
    static func checkRedacted(_ credentials: Credentials) {
        func printed(_ credentials: Credentials) -> [String] {
            var dumped = ""
            dump(Authorization(credentials), to: &dumped)
            var dumpedUserPass = ""
            if let userPass = try? credentials.userPass { dump(userPass, to: &dumpedUserPass) }
            return [String(describing: credentials), String(reflecting: credentials), String(describing: Authorization(credentials)), dumped, dumpedUserPass]
        }
        // A token68 for a token68, one parameter for any, and nothing for nothing: the same shape,
        // so only what is redacted differs. Basic's is a user-pass, so its user-pass prints too.
        let twin: Credentials? = if credentials.token68 != nil {
            try? Credentials(scheme: credentials.scheme, token68: credentials.scheme.lowercased() == "basic" ? "ejo=" : "Z")
        } else if credentials.parameters.isEmpty {
            credentials
        } else {
            try? Credentials(scheme: credentials.scheme, parameters: [AuthenticationParameter(name: "z", value: "")])
        }
        guard let twin else {
            check(false, "no twin for \(Authorization(credentials).fieldValue.debugDescription)")
            return
        }
        let actual = printed(credentials)
        let expected = printed(twin)
        // A user-pass that doesn't decode prints nothing, which says nothing about the twin's.
        check(Array(actual.prefix(4)) == Array(expected.prefix(4)) && (actual[4].isEmpty || actual[4] == expected[4]), "\(Authorization(credentials).fieldValue.debugDescription) prints as \(actual), unlike \(expected)")
    }

    /// Checks Basic credentials built from a user-id and password against RFC 7617 §2.
    static func checkBasic(_ input: inout FuzzInput) {
        func text() -> String { String((0 ..< input.int(in: 0 ... 4)).map { _ in userPassCharacters[input.int(below: userPassCharacters.count)] }) }
        let userID = text()
        let password = text()
        let isControl: (Unicode.Scalar) -> Bool = { $0.value < 0x20 || $0.value == 0x7F }
        let expectedValid = !userID.contains(":") && !userID.unicodeScalars.contains(where: isControl) && !password.unicodeScalars.contains(where: isControl)
        let actual = try? Credentials.basic(userID: userID, password: password)
        check((actual != nil) == expectedValid, "basic(userID: \(userID.debugDescription), password: \(password.debugDescription)) is \(String(describing: actual?.token68))")
        guard let actual else { return }
        let expectedToken68 = Data("\(userID):\(password)".precomposedStringWithCanonicalMapping.utf8).base64EncodedString()
        check(actual.token68 == expectedToken68, "basic(userID: \(userID.debugDescription), password: \(password.debugDescription)) encoded as \(String(describing: actual.token68))")
        let decoded = try? actual.userPass
        check(decoded?.userID == userID && decoded?.password == password, "basic(userID: \(userID.debugDescription), password: \(password.debugDescription)) decoded as \(String(describing: decoded))")
        checkRedacted(actual)
    }

    /// Up to four challenges: a scheme alone, a token68 or up to three parameters, from small
    /// alphabets.
    static func builtModel(_ input: inout FuzzInput) -> [Reference.Model] {
        func word(_ characters: [Character], _ range: ClosedRange<Int>) -> String {
            String((0 ..< input.int(in: range)).map { _ in characters[input.int(below: characters.count)] })
        }
        return (0 ..< input.int(in: 0 ... 4)).map { _ in
            let scheme = word(schemeCharacters, 1 ... 2)
            switch input.int(below: 3) {
            case 0:
                return Reference.Model(scheme: scheme, token68: nil, parameters: [])
            case 1:
                return Reference.Model(scheme: scheme, token68: word(token68Characters, 1 ... 3) + String(repeating: "=", count: input.int(below: 3)), parameters: [])
            default:
                return Reference.Model(scheme: scheme, token68: nil, parameters: builtParameters(&input, upTo: 3))
            }
        }
    }

    /// Up to `limit` parameters from small alphabets, with distinct names: names are distinct in
    /// a challenge or an Authentication-Info, compared case-insensitively.
    static func builtParameters(_ input: inout FuzzInput, upTo limit: Int) -> [Reference.Parameter] {
        func word(_ characters: [Character], _ range: ClosedRange<Int>) -> String {
            String((0 ..< input.int(in: range)).map { _ in characters[input.int(below: characters.count)] })
        }
        var parameters: [Reference.Parameter] = []
        for _ in 0 ..< input.int(in: 0 ... limit) {
            let name = word(nameCharacters, 1 ... 2)
            guard !parameters.contains(where: { $0.name.lowercased() == name.lowercased() }) else { continue }
            parameters.append(Reference.Parameter(name: name, value: word(valueCharacters, 0 ... 3)))
        }
        return parameters
    }

    /// The parameters spelled as a list, with case, value forms, BWS, OWS and empty elements as
    /// the input picks.
    static func spelledParameters(_ parameters: [Reference.Parameter], _ input: inout FuzzInput) -> String {
        var text = input.int(below: 2) == 0 ? whitespace(&input) : separator(&input)
        for (index, parameter) in parameters.enumerated() {
            if index > 0 { text += separator(&input) }
            text += spelledParameter(parameter, &input)
        }
        return text + (input.int(below: 2) == 0 ? whitespace(&input) : separator(&input))
    }

    /// The challenges spelled as a list, with case, value forms, BWS, OWS and empty elements as
    /// the input picks.
    static func spelled(_ model: [Reference.Model], _ input: inout FuzzInput) -> String {
        var text = input.int(below: 2) == 0 ? whitespace(&input) : separator(&input)
        for (index, challenge) in model.enumerated() {
            if index > 0 { text += separator(&input) }
            text += anyCase(challenge.scheme, &input)
            if let token68 = challenge.token68 {
                text += String(repeating: " ", count: 1 + input.int(below: 2)) + token68
            } else if !challenge.parameters.isEmpty {
                text += String(repeating: " ", count: 1 + input.int(below: 2))
                if input.int(below: 4) == 0 { text += "," + whitespace(&input) }
                for (parameterIndex, parameter) in challenge.parameters.enumerated() {
                    if parameterIndex > 0 { text += separator(&input) }
                    text += spelledParameter(parameter, &input)
                }
            }
        }
        return text + (input.int(below: 2) == 0 ? whitespace(&input) : separator(&input))
    }

    /// Optional whitespace.
    static func whitespace(_ input: inout FuzzInput) -> String {
        ["", "", " ", "\t", " \t "][input.int(below: 5)]
    }

    /// A comma with whitespace around it, then empty elements.
    static func separator(_ input: inout FuzzInput) -> String {
        var text = whitespace(&input) + ","
        for _ in 0 ..< input.int(below: 3) { text += whitespace(&input) + "," }
        return text + whitespace(&input)
    }

    /// `text` with each letter in either case.
    static func anyCase(_ text: String, _ input: inout FuzzInput) -> String {
        String(text.map { input.int(below: 2) == 0 ? Character($0.uppercased()) : Character($0.lowercased()) })
    }

    /// A parameter, its name in any case, BWS on either side of its `=`, and its value as a token
    /// when it is one and the input says so, and otherwise as a quoted-string with any character
    /// escaped.
    static func spelledParameter(_ parameter: Reference.Parameter, _ input: inout FuzzInput) -> String {
        let value = parameter.value
        let isToken = !value.isEmpty && value.allSatisfy { "!#$%&'*+-.^_`|~".contains($0) || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
        var spelledValue = "\""
        if isToken, input.int(below: 2) == 0 {
            spelledValue = value
        } else {
            for character in value {
                if character == "\"" || character == "\\" || input.int(below: 4) == 0 { spelledValue += "\\" }
                spelledValue.append(character)
            }
            spelledValue += "\""
        }
        return anyCase(parameter.name, &input) + whitespace(&input) + "=" + whitespace(&input) + spelledValue
    }
}

/// The naive reference: the value split into list elements at the commas outside
/// quoted-strings, each element read with a regular expression transliterated from RFC 9110
/// §11's ABNF, and the elements put together into challenges in order.
///
/// RFC 9110's `#challenge`, with each challenge's own `#auth-param` inside it, written as one
/// expression is ambiguous about which list a comma belongs to (§11.6.1's note) and backtracks
/// exponentially over runs of commas and spaces. Splitting first removes the choice: in a value the
/// grammar accepts, every `"` opens or closes a quoted-string, so the commas outside them are
/// exactly the list's separators, and each element is then one of a few shapes, none of which
/// another also fits. Possessive quantifiers, as each run is followed by a character it can't hold.
enum Reference {
    struct Parameter: Equatable, CustomStringConvertible {
        let name: String
        let value: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name == rhs.name && Array(lhs.value.utf8) == Array(rhs.value.utf8)
        }

        var description: String { "\(name)=\(value.debugDescription)" }
    }

    /// A challenge or credentials as plain parts, compared as written.
    struct Model: Equatable, CustomStringConvertible {
        let scheme: String
        let token68: String?
        let parameters: [Parameter]

        init(scheme: String, token68: String?, parameters: [Parameter]) {
            self.scheme = scheme
            self.token68 = token68
            self.parameters = parameters
        }

        init(_ challenge: Challenge) {
            self.init(scheme: challenge.scheme, token68: challenge.token68, parameters: challenge.parameters.map { Parameter(name: $0.name, value: $0.value) })
        }

        init(_ credentials: Credentials) {
            self.init(scheme: credentials.scheme, token68: credentials.token68, parameters: credentials.parameters.map { Parameter(name: $0.name, value: $0.value) })
        }

        /// The parts RFC 9110 compares case-insensitively, lowercased.
        var comparable: Model {
            Model(scheme: scheme.lowercased(), token68: token68, parameters: parameters.map { Parameter(name: $0.name.lowercased(), value: $0.value) })
        }

        var description: String { "\(scheme) \(token68 ?? parameters.description)" }
    }

    /// What one list element is.
    enum Element {
        case empty
        /// A challenge's start: its scheme, then a token68, its first parameter, or nothing, and
        /// whether parameters may follow.
        case challenge(Model, takesParameters: Bool)
        case parameter(Parameter)
    }

    // RFC 9110 §5.6.2 tchar and token, §5.6.3 OWS, §5.6.4 quoted-string, §11.2 token68 and
    // auth-param, §11.3 challenge. obs-text is any scalar past ASCII, whose UTF-8 bytes are all
    // 0x80 or more.
    static let token = #"[!#$%&'*+\-.^_`|~0-9A-Za-z]++"#
    static let token68 = #"[A-Za-z0-9\-._~+/]++=*+"#
    static let quotedString = #""(?:[\t \x{21}\x{23}-\x{5B}\x{5D}-\x{7E}\x{80}-\x{10FFFF}]|\\[\t \x{21}-\x{7E}\x{80}-\x{10FFFF}])*+""#
    static let parameter = "(\(token))[ \\t]*+=[ \\t]*+(\(token)|\(quotedString))"
    // Compiled once, as compiling them for every input slows the run a hundredfold. Regex isn't
    // Sendable; libFuzzer calls the target on one thread.
    // The patterns are literals that compile, so the force unwraps can't fire.
    nonisolated(unsafe) static let parameterPattern = try! Regex(parameter).matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let schemePattern = try! Regex("(\(token))").matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let token68ChallengePattern = try! Regex("(\(token)) ++(\(token68))").matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) static let parameterChallengePattern = try! Regex("(\(token)) ++\(parameter)").matchingSemantics(.unicodeScalar)

    /// Reads `fieldValue` as `#challenge`, or gives `nil` when the grammar rejects it.
    static func challenges(_ fieldValue: String) -> [Model]? {
        var challenges: [Model] = []
        var takesParameters = false
        for raw in elements(fieldValue) {
            switch element(raw) {
            case nil: return nil
            case .empty: continue
            case .challenge(let challenge, let takes):
                challenges.append(challenge)
                takesParameters = takes
            case .parameter(let parameter):
                guard takesParameters, let last = challenges.popLast() else { return nil }
                challenges.append(Model(scheme: last.scheme, token68: nil, parameters: last.parameters + [parameter]))
            }
        }
        return challenges.allSatisfy(\.hasDistinctNames) ? challenges : nil
    }

    /// Reads `fieldValue` as one `credentials`, or gives `nil` when the grammar rejects it.
    static func credentials(_ fieldValue: String) -> Model? {
        let raws = elements(fieldValue)
        guard case .challenge(var credentials, let takesParameters) = element(raws[0]) else { return nil }
        // A token68 or a scheme with no space after it is the whole value.
        guard takesParameters || raws.count == 1 else { return nil }
        for raw in raws.dropFirst() {
            switch element(raw) {
            case .empty: continue
            case .parameter(let parameter): credentials = Model(scheme: credentials.scheme, token68: nil, parameters: credentials.parameters + [parameter])
            default: return nil
            }
        }
        return credentials.hasDistinctNames ? credentials : nil
    }

    /// Reads `fieldValue` as `#auth-param` (RFC 9110 §11.6.3, §11.7.3), or gives `nil` when the
    /// grammar rejects it or a name occurs twice.
    static func parameters(_ fieldValue: String) -> [Parameter]? {
        var parameters: [Parameter] = []
        for raw in elements(fieldValue) {
            switch element(raw) {
            case .empty: continue
            case .parameter(let parameter): parameters.append(parameter)
            default: return nil
            }
        }
        return Model(scheme: "", token68: nil, parameters: parameters).hasDistinctNames ? parameters : nil
    }

    /// The text between the commas outside quoted-strings, OWS included.
    static func elements(_ fieldValue: String) -> [String] {
        var elements = [""]
        var isQuoted = false
        var isEscaped = false
        for scalar in fieldValue.unicodeScalars {
            if isQuoted {
                if isEscaped { isEscaped = false } else if scalar == "\\" { isEscaped = true } else if scalar == "\"" { isQuoted = false }
            } else if scalar == "\"" {
                isQuoted = true
            } else if scalar == "," {
                elements.append("")
                continue
            }
            elements[elements.count - 1].unicodeScalars.append(scalar)
        }
        return elements
    }

    /// What one element is, or `nil` for one no shape fits.
    static func element(_ raw: String) -> Element? {
        let leading = String(raw.unicodeScalars.drop { $0 == " " || $0 == "\t" })
        var text = leading
        while let last = text.unicodeScalars.last, last == " " || last == "\t" { text.unicodeScalars.removeLast() }
        if text.isEmpty { return .empty }
        if let match = try? parameterPattern.wholeMatch(in: text) {
            return .parameter(Parameter(name: String(match.output[1].substring!), value: unquoted(match.output[2].substring!)))
        }
        if let match = try? schemePattern.wholeMatch(in: text) {
            let scheme = String(match.output[1].substring!)
            // A space straight after the scheme opens its parameter list, even with none in it.
            let spaced = leading.unicodeScalars.dropFirst(scheme.unicodeScalars.count).first == " "
            return .challenge(Model(scheme: scheme, token68: nil, parameters: []), takesParameters: spaced)
        }
        if let match = try? token68ChallengePattern.wholeMatch(in: text) {
            return .challenge(Model(scheme: String(match.output[1].substring!), token68: String(match.output[2].substring!), parameters: []), takesParameters: false)
        }
        if let match = try? parameterChallengePattern.wholeMatch(in: text) {
            let parameter = Parameter(name: String(match.output[2].substring!), value: unquoted(match.output[3].substring!))
            return .challenge(Model(scheme: String(match.output[1].substring!), token68: nil, parameters: [parameter]), takesParameters: true)
        }
        return nil
    }

    /// A token as it is, or a quoted-string without its quotes, each quoted-pair replaced by the
    /// scalar after the backslash.
    static func unquoted(_ value: Substring) -> String {
        // By scalar: a quote followed by a combining mark is one Character, not a quote.
        guard value.unicodeScalars.first == "\"" else { return String(value) }
        var text = ""
        var isEscaped = false
        for scalar in value.unicodeScalars.dropFirst().dropLast() {
            if !isEscaped, scalar == "\\" {
                isEscaped = true
                continue
            }
            isEscaped = false
            text.unicodeScalars.append(scalar)
        }
        return text
    }
}

extension Reference.Model {
    /// Whether no two parameters share a name, compared case-insensitively.
    var hasDistinctNames: Bool {
        Set(parameters.map { $0.name.lowercased() }).count == parameters.count
    }
}
