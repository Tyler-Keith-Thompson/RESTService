// Property tests of AcceptEncoding: any list of codings and weights serializes and parses back to
// itself, and parses to the same preferences through any spelling RFC 9110 allows (optional
// whitespace, empty elements, the q in either case, a weight of 1 written or not, trailing zeros).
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

@Suite("AcceptEncoding: properties")
struct AcceptEncodingPropertyTests {
    /// Characters a coding may hold: few, so codings collide often, in both cases, with `*` and
    /// tchar's symbols.
    static let codingCharacters: [Character] = Array("gzipGZIP*!~-.09")

    @Test("Any list of codings and weights serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let codings = (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                String((0 ..< generator.integer(in: 1 ... 4)).map { _ in Self.codingCharacters[generator.integer(in: 0 ..< Self.codingCharacters.count)] })
            }
            let thousandths = codings.map { _ in generator.bernoulli(0.3) ? 1000 : generator.integer(in: 0 ... 1000) }
            let expected = try AcceptEncoding(zip(codings, thousandths).map { try AcceptEncoding.Preference(coding: $0, quality: QualityValue(thousandths: $1)) })

            let actual = try AcceptEncoding(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.preferences.map(\.coding) == codings)
            #expect(actual.preferences.map(\.quality.thousandths) == thousandths)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any list of codings and weights, spelled any way RFC 9110 allows, parses to the same preferences", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let codings = (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                String((0 ..< generator.integer(in: 1 ... 4)).map { _ in Self.codingCharacters[generator.integer(in: 0 ..< Self.codingCharacters.count)] })
            }
            let thousandths = codings.map { _ in generator.bernoulli(0.3) ? 1000 : generator.integer(in: 0 ... 1000) }
            let whitespace = ["", "", " ", "\t", " \t "]
            let separators = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t", ",", " , "]
            let elements = zip(codings, thousandths).map { coding, weight in
                // A weight of 1 may be left out; any weight may carry zeros after its last
                // nonzero decimal, up to three decimals.
                let decimals = String(String(weight % 1000 + 1000).dropFirst())
                let kept = decimals.reversed().drop { $0 == "0" }.count
                let digits = String(decimals.prefix(generator.integer(in: kept ... 3)))
                let qvalue = weight == 1000 ? "1" + (generator.bernoulli(0.5) ? "." + String(repeating: "0", count: generator.integer(in: 0 ... 3)) : "") : "0" + (digits.isEmpty && generator.bernoulli(0.5) ? "" : "." + digits)
                let q = generator.bernoulli(0.5) ? "q" : "Q"
                let written = weight == 1000 && generator.bernoulli(0.5)
                    ? ""
                    : whitespace[generator.integer(in: 0 ..< whitespace.count)] + ";" + whitespace[generator.integer(in: 0 ..< whitespace.count)] + q + "=" + qvalue
                return coding + written
            }
            let fieldValue = ends[generator.integer(in: 0 ..< ends.count)]
                + elements.enumerated().map { index, element in (index == 0 ? "" : separators[generator.integer(in: 0 ..< separators.count)]) + element }.joined()
                + ends[generator.integer(in: 0 ..< ends.count)]

            let actual = try AcceptEncoding(fieldValue)

            #expect(actual.preferences.map(\.coding) == codings, "\(fieldValue)")
            #expect(actual.preferences.map(\.quality.thousandths) == thousandths, "\(fieldValue)")
        }
    }
}
