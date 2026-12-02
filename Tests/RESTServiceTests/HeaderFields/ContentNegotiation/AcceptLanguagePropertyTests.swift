// Property tests of AcceptLanguage: any list of language ranges and weights serializes and parses
// back to itself, and parses to the same preferences through any spelling RFC 9110 allows
// (optional whitespace, empty elements, the q in either case, a weight of 1 written or not).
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

@Suite("AcceptLanguage: properties")
struct AcceptLanguagePropertyTests {
    /// Letters for a first subtag, few and in both cases so ranges collide often.
    static let letters: [Character] = Array("enENzZ")
    /// Letters and digits for later subtags.
    static let alphanumerics: [Character] = Array("gbGB419")

    @Test("Any list of language ranges and weights serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Subtags of one to eight characters, the bounds of RFC 4647 §2.1's 1*8, or `*`.
            let ranges: [[String]] = (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                if generator.bernoulli(0.1) { return ["*"] }
                let first = String((0 ..< generator.integer(in: 1 ... 8)).map { _ in Self.letters[generator.integer(in: 0 ..< Self.letters.count)] })
                let rest = (0 ..< generator.integer(in: 0 ... 3)).map { _ in
                    String((0 ..< generator.integer(in: 1 ... 8)).map { _ in Self.alphanumerics[generator.integer(in: 0 ..< Self.alphanumerics.count)] })
                }
                return [first] + rest
            }
            let thousandths = ranges.map { _ in generator.bernoulli(0.3) ? 1000 : generator.integer(in: 0 ... 1000) }
            let expected = try AcceptLanguage(zip(ranges, thousandths).map {
                try AcceptLanguage.Preference(languageRange: LanguageRange(subtags: $0), quality: QualityValue(thousandths: $1))
            })

            let actual = try AcceptLanguage(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.preferences.map(\.languageRange.subtags) == ranges)
            #expect(actual.preferences.map(\.quality.thousandths) == thousandths)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any list of language ranges and weights, spelled any way RFC 9110 allows, parses to the same preferences", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let ranges: [[String]] = (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                if generator.bernoulli(0.1) { return ["*"] }
                let first = String((0 ..< generator.integer(in: 1 ... 8)).map { _ in Self.letters[generator.integer(in: 0 ..< Self.letters.count)] })
                let rest = (0 ..< generator.integer(in: 0 ... 3)).map { _ in
                    String((0 ..< generator.integer(in: 1 ... 8)).map { _ in Self.alphanumerics[generator.integer(in: 0 ..< Self.alphanumerics.count)] })
                }
                return [first] + rest
            }
            let thousandths = ranges.map { _ in generator.bernoulli(0.3) ? 1000 : generator.integer(in: 0 ... 1000) }
            let whitespace = ["", "", " ", "\t", " \t "]
            let separators = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t", ",", " , "]
            let elements = zip(ranges, thousandths).map { subtags, weight in
                let decimals = String(String(weight % 1000 + 1000).dropFirst())
                let qvalue = weight == 1000 ? "1.000" : "0." + decimals
                let q = generator.bernoulli(0.5) ? "q" : "Q"
                let written = weight == 1000 && generator.bernoulli(0.5)
                    ? ""
                    : whitespace[generator.integer(in: 0 ..< whitespace.count)] + ";" + whitespace[generator.integer(in: 0 ..< whitespace.count)] + q + "=" + qvalue
                return subtags.joined(separator: "-") + written
            }
            let fieldValue = ends[generator.integer(in: 0 ..< ends.count)]
                + elements.enumerated().map { index, element in (index == 0 ? "" : separators[generator.integer(in: 0 ..< separators.count)]) + element }.joined()
                + ends[generator.integer(in: 0 ..< ends.count)]

            let actual = try AcceptLanguage(fieldValue)

            #expect(actual.preferences.map(\.languageRange.subtags) == ranges, "\(fieldValue)")
            #expect(actual.preferences.map(\.quality.thousandths) == thousandths, "\(fieldValue)")
        }
    }
}
