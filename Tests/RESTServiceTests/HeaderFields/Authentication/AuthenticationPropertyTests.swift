// Property tests of the authentication fields: any list of challenges, any credentials and any
// list of parameters (Authentication-Info) serialize and parse back to themselves, a list spelled
// from a naive model in any way RFC 9110 §11 lets a sender or recipient write it (any case, either
// value form, BWS, OWS and empty elements) parses to the model, and any user-id and password Basic
// accepts decode back.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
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
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let models = (0 ..< generator.integer(in: 0 ... 5)).map { _ in Self.model(&generator) }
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
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let model = Self.model(&generator)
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
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let models = (0 ..< generator.integer(in: 0 ... 4)).map { _ in Self.model(&generator) }
            let choices = (0 ..< 64).map { _ in generator.integer(in: 0 ... 255) }
            let expected = try models.map(Self.challenge)
            var spelling = Spelling(choices: choices)
            let fieldValue = spelling.list(expected)

            let actual = try WWWAuthenticate(fieldValue)

            #expect(actual.challenges == expected, "\(fieldValue.debugDescription)")
        }
    }

    @Test("Any list of parameters serializes as Authentication-Info and Proxy-Authentication-Info and parses back to the same parameters", .tags(.randomized))
    func parametersRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let expected = try AuthenticationInfo(Self.parameters(&generator))

            let actual = try AuthenticationInfo(expected.fieldValue)
            let actualProxy = try ProxyAuthenticationInfo(ProxyAuthenticationInfo(expected.parameters).fieldValue)

            #expect(actual == expected)
            #expect(actual.fieldValue == expected.fieldValue)
            #expect(actualProxy.parameters == expected.parameters)
        }
    }

    @Test("A parameter list spelled in any case, either value form, BWS around =, and any OWS and empty elements parses to its model", .tags(.randomized))
    func anyParameterSpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let expected = try Self.parameters(&generator)
            let choices = (0 ..< 64).map { _ in generator.integer(in: 0 ... 255) }
            var spelling = Spelling(choices: choices)
            let fieldValue = spelling.parameterList(expected)

            let actual = try AuthenticationInfo(fieldValue)
            let actualProxy = try ProxyAuthenticationInfo(fieldValue)

            #expect(actual.parameters == expected, "\(fieldValue.debugDescription)")
            #expect(actualProxy.parameters == expected, "\(fieldValue.debugDescription)")
        }
    }

    @Test("Any user-id without a colon and any password encode as Basic credentials and decode back", .tags(.randomized))
    func basicRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let userIDIndices = (0 ..< generator.integer(in: 0 ... 8)).map { _ in generator.integer(in: 0 ..< Self.userIDCharacters.count) }
            let passwordIndices = (0 ..< generator.integer(in: 0 ... 8)).map { _ in generator.integer(in: 0 ..< Self.passwordCharacters.count) }
            let expectedUserID = String(userIDIndices.map { Self.userIDCharacters[$0] })
            let expectedPassword = String(passwordIndices.map { Self.passwordCharacters[$0] })
            let credentials = try Credentials.basic(userID: expectedUserID, password: expectedPassword)

            let actual = try #require(try Authorization(Authorization(credentials).fieldValue).credentials.userPass)

            #expect(actual.userID == expectedUserID)
            #expect(actual.password == expectedPassword)
        }
    }

    /// A challenge's choices, drawn from `generator`: its kind (a scheme alone, a token68 or
    /// parameters), scheme, token68, padding, and parameter names and values.
    static func model(_ generator: inout some RandomNumberGenerator) -> (Int, [Int], [Int], Int, [([Int], [Int])]) {
        func indices(into characters: [Character], length: ClosedRange<Int>) -> [Int] {
            (0 ..< generator.integer(in: length)).map { _ in generator.integer(in: 0 ..< characters.count) }
        }
        let kind = generator.integer(in: 0 ... 2)
        let scheme = indices(into: tokenCharacters, length: 1 ... 6)
        let token68 = indices(into: token68Characters, length: 1 ... 6)
        let padding = generator.integer(in: 0 ... 2)
        let parameters = (0 ..< generator.integer(in: 0 ... 4)).map { _ in
            (indices(into: tokenCharacters, length: 1 ... 5), indices(into: valueCharacters, length: 0 ... 6))
        }
        return (kind, scheme, token68, padding, parameters)
    }

    /// Up to five parameters drawn from `generator`, with distinct names.
    static func parameters(_ generator: inout some RandomNumberGenerator) throws -> [AuthenticationParameter] {
        func indices(into characters: [Character], length: ClosedRange<Int>) -> [Int] {
            (0 ..< generator.integer(in: length)).map { _ in generator.integer(in: 0 ..< characters.count) }
        }
        return try (0 ..< generator.integer(in: 0 ... 5)).map { index in
            // A position suffix keeps the names distinct, whatever their case.
            try AuthenticationParameter(
                name: String(indices(into: tokenCharacters, length: 1 ... 5).map { tokenCharacters[$0] }) + "\(index)",
                value: String(indices(into: valueCharacters, length: 0 ... 6).map { valueCharacters[$0] })
            )
        }
    }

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

    /// The parameters as a list, with OWS and empty elements around and between them.
    mutating func parameterList(_ parameters: [AuthenticationParameter]) -> String {
        var text = choose(below: 2) == 0 ? whitespace() : separator()
        for (index, parameter) in parameters.enumerated() {
            if index > 0 { text += separator() }
            text += self.parameter(parameter)
        }
        return text + (choose(below: 2) == 0 ? whitespace() : separator())
    }
}
