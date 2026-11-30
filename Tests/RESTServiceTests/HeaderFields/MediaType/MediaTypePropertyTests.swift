// Property tests of MediaType: any media type serializes and parses back to itself, part for
// part, its quoted parameter values included, and changing the case of what RFC 9110 §8.3.1 makes
// case-insensitive leaves it equal, with an equal hash.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Generators
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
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
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Indices into `characters`, as many as a draw from `length` picks.
            func indices(into characters: [Character], length: ClosedRange<Int>) -> [Int] {
                (0 ..< generator.integer(in: length)).map { _ in generator.integer(in: 0 ..< characters.count) }
            }
            let type = indices(into: Self.tokenCharacters, length: 1 ... 8)
            let subtype = indices(into: Self.tokenCharacters, length: 1 ... 8)
            let names = (0 ..< generator.integer(in: 0 ... 4)).map { _ in indices(into: Self.tokenCharacters, length: 1 ... 6) }
            let values = (0 ..< 4).map { _ in indices(into: Self.valueCharacters, length: 0 ... 8) }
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
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func token() -> [Int] {
                (0 ..< generator.integer(in: 1 ... 8)).map { _ in generator.integer(in: 0 ..< Self.tokenCharacters.count) }
            }
            let type = token()
            let subtype = token()
            let charset = token()
            let flips = (0 ..< 32).map { _ in generator.bernoulli(0.5) }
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
