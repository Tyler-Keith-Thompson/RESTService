// Property tests of Allow: any list of methods serializes and parses back to itself, and parses to
// the same methods through any spelling RFC 9110 §5.6.1.2 has a recipient accept.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Generators
import HTTPTypes
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("Allow: properties")
struct AllowPropertyTests {
    /// Characters a method may hold: few, so methods collide often, in both cases, with tchar's
    /// symbols at its edges (`!`, `~`) and the ones RFC 9110 §5.6.2 lists between them.
    static let methodCharacters: [Character] = Array("GETgetP!~#$%&'*+-.^_`|09")

    @Test("Any list of methods serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let tokens = (0 ..< generator.integer(in: 0 ... 6)).map { _ in
                String((0 ..< generator.integer(in: 1 ... 4)).map { _ in Self.methodCharacters[generator.integer(in: 0 ..< Self.methodCharacters.count)] })
            }
            let methods = try tokens.map { try #require(HTTPRequest.Method($0)) }
            let expected = Allow(methods)

            let actual = try Allow(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.methods.map(\.rawValue) == tokens)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any list of methods, spelled with any optional whitespace and empty elements, parses to the same methods", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let tokens = (0 ..< generator.integer(in: 0 ... 6)).map { _ in
                String((0 ..< generator.integer(in: 1 ... 4)).map { _ in Self.methodCharacters[generator.integer(in: 0 ..< Self.methodCharacters.count)] })
            }
            let spellings = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t", ",", " , "]
            let separators = tokens.indices.dropFirst().map { _ in spellings[generator.integer(in: 0 ..< spellings.count)] }
            let leading = ends[generator.integer(in: 0 ..< ends.count)]
            let trailing = ends[generator.integer(in: 0 ..< ends.count)]
            let fieldValue = leading
                + tokens.enumerated().map { index, token in (index == 0 ? "" : separators[index - 1]) + token }.joined()
                + trailing
            let expected = try tokens.map { try #require(HTTPRequest.Method($0)) }

            let actual = try Allow(fieldValue)

            #expect(actual.methods == expected)
        }
    }
}
