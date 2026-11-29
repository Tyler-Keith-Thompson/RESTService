// Property tests of MediaType: any media type serializes and parses back to itself, part for
// part, its quoted parameter values included, and changing the case of what RFC 9110 §8.3.1 makes
// case-insensitive leaves it equal, with an equal hash.

import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("MediaType: properties")
struct MediaTypePropertyTests {
    /// Characters a token may hold, letters in both cases.
    static let tokenCharacters: [Character] = Array("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    /// Characters a parameter value may hold: token characters, delimiters, the two a
    /// quoted-string escapes, a space, a tab and obs-text.
    static let valueCharacters: [Character] = Array("aZ09-.+_\"\\ \t;=,/()<>?@[]{}:éß日")

    @Test("Any media type serializes and parses back to the same type, subtype and parameters, in order", .tags(.randomized))
    func roundTrip() async {
        let token = Gen.int(in: 0 ... Self.tokenCharacters.count - 1).array(of: 1 ... 8)
        let value = Gen.int(in: 0 ... Self.valueCharacters.count - 1).array(of: 0 ... 8)
        let parameters = Gen.int(in: 0 ... Self.tokenCharacters.count - 1).array(of: 1 ... 6).array(of: 0 ... 4)
        let values = value.array(of: 4)

        await propertyCheck(count: 500, input: token, token, parameters, values) { type, subtype, names, values in
            let typeText = String(type.map { Self.tokenCharacters[$0] })
            let subtypeText = String(subtype.map { Self.tokenCharacters[$0] })
            // A position suffix keeps the names distinct, whatever their case.
            let parameterList = names.enumerated().map { index, name in
                (String(name.map { Self.tokenCharacters[$0] }) + "\(index)", String(values[index].map { Self.valueCharacters[$0] }))
            }
            let built = try? MediaType(
                type: typeText,
                subtype: subtypeText,
                parameters: parameterList.map { try MediaType.Parameter(name: $0.0, value: $0.1) }
            )
            let expected = try #require(built)

            let actual = try MediaType(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.type == typeText)
            #expect(actual.subtype == subtypeText)
            #expect(actual.parameters.map(\.name) == parameterList.map(\.0))
            #expect(actual.parameters.map(\.value) == parameterList.map(\.1))
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Changing the case of the type, subtype, parameter names and a charset value leaves a media type equal, with an equal hash", .tags(.randomized))
    func caseInsensitivity() async {
        let token = Gen.int(in: 0 ... Self.tokenCharacters.count - 1).array(of: 1 ... 8)
        let flips = Gen.bool.array(of: 32)

        await propertyCheck(count: 500, input: token, token, token, flips) { type, subtype, charset, flips in
            let flipped = { (text: String, offset: Int) in
                String(text.enumerated().map { index, character in
                    flips[(index + offset) % flips.count] ? Character(character.uppercased()) : Character(character.lowercased())
                })
            }
            let typeText = String(type.map { Self.tokenCharacters[$0] })
            let subtypeText = String(subtype.map { Self.tokenCharacters[$0] })
            let charsetText = String(charset.map { Self.tokenCharacters[$0] })
            let expected = try MediaType("\(typeText)/\(subtypeText);charset=\(charsetText);format=Flowed")
            let fieldValue = "\(flipped(typeText, 0))/\(flipped(subtypeText, 8));\(flipped("charset", 16))=\(flipped(charsetText, 24));format=Flowed"

            let actual = try MediaType(fieldValue)

            #expect(actual == expected)
            #expect(actual.hashValue == expected.hashValue)
        }
    }
}
