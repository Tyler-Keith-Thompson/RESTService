// Property tests of AcceptPatch: any list of one or more media types serializes and parses back to
// itself, part for part, and parses to the same media types through any spelling RFC 9110
// §5.6.1.2 has a recipient accept.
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

@Suite("AcceptPatch: properties")
struct AcceptPatchPropertyTests {
    /// Characters a token may hold: few, so media types collide often, in both cases, with tchar's
    /// symbols at its edges (`!`, `~`) and the ones RFC 9110 §5.6.2 lists between them.
    static let tokenCharacters: [Character] = Array("aBjx+-.!~#$%&'*^_`|09")
    /// Characters a parameter value may hold: token characters, the list's and parameters'
    /// delimiters, the two a quoted-string escapes, a space, a tab and obs-text.
    static let valueCharacters: [Character] = Array("aZ9-\"\\ \t;=,/é")

    @Test("Any list of media types serializes and parses back to the same media types, in order, part for part", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func text(from characters: [Character], length: ClosedRange<Int>) -> String {
                String((0 ..< generator.integer(in: length)).map { _ in characters[generator.integer(in: 0 ..< characters.count)] })
            }
            let parts = (0 ..< generator.integer(in: 1 ... 5)).map { _ in
                (
                    type: text(from: Self.tokenCharacters, length: 1 ... 4),
                    subtype: text(from: Self.tokenCharacters, length: 1 ... 4),
                    // A position suffix keeps the names distinct, whatever their case.
                    parameters: (0 ..< generator.integer(in: 0 ... 3)).map { index in
                        (name: text(from: Self.tokenCharacters, length: 1 ... 3) + "\(index)", value: text(from: Self.valueCharacters, length: 0 ... 5))
                    }
                )
            }
            let mediaTypes = try parts.map { part in
                try MediaType(type: part.type, subtype: part.subtype, parameters: part.parameters.map { try MediaType.Parameter(name: $0.name, value: $0.value) })
            }
            let expected = try AcceptPatch(mediaTypes)

            let actual = try AcceptPatch(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.mediaTypes.map(\.type) == parts.map(\.type))
            #expect(actual.mediaTypes.map(\.subtype) == parts.map(\.subtype))
            #expect(actual.mediaTypes.map { $0.parameters.map(\.name) } == parts.map { $0.parameters.map(\.name) })
            #expect(actual.mediaTypes.map { $0.parameters.map(\.value) } == parts.map { $0.parameters.map(\.value) })
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any list of media types, spelled with any optional whitespace and empty elements, parses to the same media types", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func token() -> String {
                String((0 ..< generator.integer(in: 1 ... 4)).map { _ in Self.tokenCharacters[generator.integer(in: 0 ..< Self.tokenCharacters.count)] })
            }
            let elements = (0 ..< generator.integer(in: 1 ... 5)).map { _ in
                "\(token())/\(token())" + (generator.bernoulli(0.5) ? ";p=\(token())" : "")
            }
            let spellings = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t", ",", " , "]
            let separators = elements.indices.dropFirst().map { _ in spellings[generator.integer(in: 0 ..< spellings.count)] }
            let leading = ends[generator.integer(in: 0 ..< ends.count)]
            let trailing = ends[generator.integer(in: 0 ..< ends.count)]
            let fieldValue = leading
                + elements.enumerated().map { index, element in (index == 0 ? "" : separators[index - 1]) + element }.joined()
                + trailing
            let expected = try elements.map { try MediaType($0) }

            let actual = try AcceptPatch(fieldValue)

            #expect(actual.mediaTypes == expected)
        }
    }
}
