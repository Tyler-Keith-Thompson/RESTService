// Property tests of the authentication fields: any list of challenges and any credentials
// serialize and parse back to themselves, a list spelled from a naive model in any way RFC 9110
// §11 lets a sender or recipient write it (any case, either value form, BWS, OWS and empty
// elements) parses to the model, and any user-id and password Basic accepts decode back.

import Foundation
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("Authentication: properties")
struct AuthenticationPropertyTests {
    /// Characters a token may hold, letters in both cases.
    static let tokenCharacters: [Character] = Array("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    /// Characters a token68 may hold before its padding.
    static let token68Characters: [Character] = Array("abcXYZ019-._~+/")
    /// Characters a parameter value may hold: token characters, delimiters, the two a
    /// quoted-string escapes, a space, a tab and obs-text.
    static let valueCharacters: [Character] = Array("aZ09-.+_=\"\\ \t;,/()<>?@[]{}:éß日")
    /// Characters a Basic user-id may hold: anything but a colon and the controls.
    static let userIDCharacters: [Character] = Array("aZ09 -._~!\"\\/=@é日\u{A3}")
    /// Characters a Basic password may hold: a user-id's and a colon.
    static let passwordCharacters: [Character] = Array("aZ09 -._~!\"\\/=@é日\u{A3}:")

    @Test("Any list of challenges serializes and parses back to the same challenges, and serializes the same way again", .tags(.randomized))
    func challengesRoundTrip() async {
        await propertyCheck(count: 500, input: Self.models.array(of: 0 ... 5)) { models in
            let expected = WWWAuthenticate(try models.map(Self.challenge))

            let actual = try WWWAuthenticate(expected.fieldValue)
            let actualProxy = try ProxyAuthenticate(ProxyAuthenticate(expected.challenges).fieldValue)

            #expect(actual == expected)
            #expect(actual.fieldValue == expected.fieldValue)
            #expect(actualProxy.challenges == expected.challenges)
        }
    }

    @Test("Any credentials serialize and parse back to the same credentials", .tags(.randomized))
    func credentialsRoundTrip() async {
        await propertyCheck(count: 500, input: Self.models) { model in
            let challenge = try Self.challenge(model)
            let expected = try challenge.token68.map { try Credentials(scheme: challenge.scheme, token68: $0) }
                ?? Credentials(scheme: challenge.scheme, parameters: challenge.parameters)

            let actual = try Authorization(Authorization(expected).fieldValue)
            let actualProxy = try ProxyAuthorization(ProxyAuthorization(expected).fieldValue)

            #expect(actual.credentials == expected)
            #expect(actualProxy.credentials == expected)
        }
    }

    @Test("A list spelled in any case, either value form, BWS around =, and any OWS and empty elements parses to its model", .tags(.randomized))
    func anySpelling() async {
        let spelling = Gen.int(in: 0 ... 255).array(of: 64)

        await propertyCheck(count: 500, input: Self.models.array(of: 0 ... 4), spelling) { models, choices in
            let expected = try models.map(Self.challenge)
            var spelling = Spelling(choices: choices)
            let fieldValue = spelling.list(expected)

            let actual = try WWWAuthenticate(fieldValue)

            #expect(actual.challenges == expected, "\(fieldValue.debugDescription)")
        }
    }

    @Test("Any user-id without a colon and any password encode as Basic credentials and decode back", .tags(.randomized))
    func basicRoundTrip() async {
        let userID = Gen.int(in: 0 ... Self.userIDCharacters.count - 1).array(of: 0 ... 8)
        let password = Gen.int(in: 0 ... Self.passwordCharacters.count - 1).array(of: 0 ... 8)

        await propertyCheck(count: 500, input: userID, password) { userIDIndices, passwordIndices in
            let expectedUserID = String(userIDIndices.map { Self.userIDCharacters[$0] })
            let expectedPassword = String(passwordIndices.map { Self.passwordCharacters[$0] })
            let credentials = try Credentials.basic(userID: expectedUserID, password: expectedPassword)

            let actual = try #require(try Authorization(Authorization(credentials).fieldValue).credentials.userPass)

            #expect(actual.userID == expectedUserID)
            #expect(actual.password == expectedPassword)
        }
    }

    /// A challenge's choices: its kind (a scheme alone, a token68 or parameters), scheme, token68,
    /// padding, and parameter names and values.
    static let models = zip(
        Gen.int(in: 0 ... 2),
        Gen.int(in: 0 ... tokenCharacters.count - 1).array(of: 1 ... 6),
        Gen.int(in: 0 ... token68Characters.count - 1).array(of: 1 ... 6),
        Gen.int(in: 0 ... 2),
        zip(Gen.int(in: 0 ... tokenCharacters.count - 1).array(of: 1 ... 5), Gen.int(in: 0 ... valueCharacters.count - 1).array(of: 0 ... 6)).array(of: 0 ... 4)
    )

    /// The challenge a model's choices describe.
    static func challenge(_ model: (Int, [Int], [Int], Int, [([Int], [Int])])) throws -> Challenge {
        let (kind, scheme, token68, padding, parameters) = model
        let schemeText = String(scheme.map { tokenCharacters[$0] })
        switch kind {
        case 0:
            return try Challenge(scheme: schemeText)
        case 1:
            return try Challenge(scheme: schemeText, token68: String(token68.map { token68Characters[$0] }) + String(repeating: "=", count: padding))
        default:
            // A position suffix keeps the names distinct, whatever their case.
            return try Challenge(scheme: schemeText, parameters: parameters.enumerated().map { index, parameter in
                try AuthenticationParameter(
                    name: String(parameter.0.map { tokenCharacters[$0] }) + "\(index)",
                    value: String(parameter.1.map { valueCharacters[$0] })
                )
            })
        }
    }
}

/// Spells challenges as a recipient must accept them, each choice read from a list of numbers.
private struct Spelling {
    let choices: [Int]
    var position = 0

    /// The next choice, below `bound`.
    mutating func choose(below bound: Int) -> Int {
        defer { position += 1 }
        return choices[position % choices.count] % bound
    }

    /// Optional whitespace.
    mutating func whitespace() -> String { ["", "", " ", "\t", " \t "][choose(below: 5)] }

    /// A comma with whitespace around it, then empty elements.
    mutating func separator() -> String {
        var text = whitespace() + "," + whitespace()
        for _ in 0 ..< choose(below: 3) { text += "," + whitespace() }
        return text
    }

    /// `text` with each ASCII letter in either case.
    mutating func anyCase(_ text: String) -> String {
        String(text.map { choose(below: 2) == 0 ? Character($0.uppercased()) : Character($0.lowercased()) })
    }

    /// `value` as a token when it is one and the choice says so, and otherwise as a quoted-string
    /// with each character escaped or not, as the choices say.
    mutating func value(_ value: String) -> String {
        let isToken = !value.isEmpty && value.utf8.allSatisfy { byte in
            AuthenticationPropertyTests.tokenCharacters.contains(Character(UnicodeScalar(byte)))
        }
        if isToken, choose(below: 2) == 0 { return value }
        var quoted = "\""
        for character in value {
            if character == "\"" || character == "\\" || choose(below: 4) == 0 { quoted += "\\" }
            quoted.append(character)
        }
        return quoted + "\""
    }

    /// A parameter, BWS on either side of its `=`.
    mutating func parameter(_ parameter: AuthenticationParameter) -> String {
        anyCase(parameter.name) + whitespace() + "=" + whitespace() + value(parameter.value)
    }

    /// The challenges as a list, with OWS and empty elements around and between them.
    mutating func list(_ challenges: [Challenge]) -> String {
        var text = choose(below: 2) == 0 ? whitespace() : separator()
        for (index, challenge) in challenges.enumerated() {
            if index > 0 { text += separator() }
            text += anyCase(challenge.scheme)
            if let token68 = challenge.token68 {
                text += String(repeating: " ", count: 1 + choose(below: 2)) + token68
            } else if !challenge.parameters.isEmpty {
                text += String(repeating: " ", count: 1 + choose(below: 2))
                // An empty element may come first, as the scheme's space opens the list.
                if choose(below: 4) == 0 { text += "," + whitespace() }
                for (parameterIndex, parameter) in challenge.parameters.enumerated() {
                    if parameterIndex > 0 { text += separator() }
                    text += self.parameter(parameter)
                }
            }
        }
        return text + (choose(below: 2) == 0 ? whitespace() : separator())
    }
}
