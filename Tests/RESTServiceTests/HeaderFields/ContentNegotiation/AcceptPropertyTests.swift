// Property tests of Accept: any list of media ranges and weights serializes and parses back to
// itself, part for part, and parses to the same preferences through any spelling RFC 9110 allows
// (optional whitespace around `;` and `,`, empty elements, empty parameters, a token value quoted
// or not, the q in either case and anywhere among the parameters, a weight of 1 written or not).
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

@Suite("Accept: properties")
struct AcceptPropertyTests {
    /// Types and subtypes: few, so ranges collide often, `*` among them.
    static let tokens: [String] = ["*", "text", "Text", "html", "json", "x+json", "a"]
    /// Parameter names, none `q`, so a range can carry several.
    static let names: [String] = ["charset", "level", "format", "a", "qq"]
    /// Characters for a parameter value: token characters, and some that must be quoted.
    static let valueCharacters: [Character] = Array("aZ9-\" \\;,=é")

    @Test("Any list of media ranges and weights serializes and parses back to itself, part for part", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let preferences = try (0 ..< generator.integer(in: 0 ... 4)).map { _ in
                var parameters: [MediaType.Parameter] = []
                for _ in 0 ..< generator.integer(in: 0 ... 3) {
                    let name = Self.names[generator.integer(in: 0 ..< Self.names.count)]
                    let value = String((0 ..< generator.integer(in: 0 ... 4)).map { _ in Self.valueCharacters[generator.integer(in: 0 ..< Self.valueCharacters.count)] })
                    if !parameters.contains(where: { $0.name == name }) { parameters.append(try MediaType.Parameter(name: name, value: value)) }
                }
                let type = Self.tokens[generator.integer(in: 0 ..< Self.tokens.count)]
                let subtype = Self.tokens[generator.integer(in: 0 ..< Self.tokens.count)]
                let thousandths = generator.bernoulli(0.3) ? 1000 : generator.integer(in: 0 ... 1000)
                return try Accept.Preference(mediaRange: MediaRange(type: type, subtype: subtype, parameters: parameters), quality: QualityValue(thousandths: thousandths))
            }
            let expected = Accept(preferences)
            let expectedParts = preferences.map { [$0.mediaRange.type, $0.mediaRange.subtype] + $0.mediaRange.parameters.flatMap { [$0.name, $0.value] } }

            let actual = try Accept(expected.fieldValue)
            let actualParts = actual.preferences.map { [$0.mediaRange.type, $0.mediaRange.subtype] + $0.mediaRange.parameters.flatMap { [$0.name, $0.value] } }

            #expect(actual == expected)
            #expect(actualParts == expectedParts)
            #expect(actual.preferences.map(\.quality) == preferences.map(\.quality))
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any list of media ranges and weights, spelled any way RFC 9110 allows, parses to the same preferences", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let whitespace = ["", "", " ", "\t", " \t "]
            let separators = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t", ",", " , "]
            var expected: [Accept.Preference] = []
            var elements: [String] = []
            for _ in 0 ..< generator.integer(in: 0 ... 4) {
                var parameters: [MediaType.Parameter] = []
                for _ in 0 ..< generator.integer(in: 0 ... 3) {
                    let name = Self.names[generator.integer(in: 0 ..< Self.names.count)]
                    let value = String((0 ..< generator.integer(in: 0 ... 4)).map { _ in Self.valueCharacters[generator.integer(in: 0 ..< Self.valueCharacters.count)] })
                    if !parameters.contains(where: { $0.name == name }) { parameters.append(try MediaType.Parameter(name: name, value: value)) }
                }
                let type = Self.tokens[generator.integer(in: 0 ..< Self.tokens.count)]
                let subtype = Self.tokens[generator.integer(in: 0 ..< Self.tokens.count)]
                let thousandths = generator.bernoulli(0.3) ? 1000 : generator.integer(in: 0 ... 1000)
                expected.append(try Accept.Preference(mediaRange: MediaRange(type: type, subtype: subtype, parameters: parameters), quality: QualityValue(thousandths: thousandths)))

                // Each parameter after OWS, `;` and OWS, its value a token or quoted, every
                // character escaped some of the time; an empty parameter now and then.
                var written = parameters.map { parameter in
                    let isToken = !parameter.value.isEmpty && parameter.value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
                    let quoted = "\"" + parameter.value.map { character in
                        character == "\"" || character == "\\" || generator.bernoulli(0.25) ? "\\\(character)" : "\(character)"
                    }.joined() + "\""
                    let value = isToken && generator.bernoulli(0.5) ? parameter.value : quoted
                    let empty = generator.bernoulli(0.2) ? whitespace[generator.integer(in: 0 ..< whitespace.count)] + ";" : ""
                    return empty + whitespace[generator.integer(in: 0 ..< whitespace.count)] + ";" + whitespace[generator.integer(in: 0 ..< whitespace.count)] + parameter.name + "=" + value
                }
                // The weight anywhere among the parameters (RFC 9110 §12.5.1), or left out at 1.
                if thousandths != 1000 || generator.bernoulli(0.5) {
                    let decimals = String(String(thousandths % 1000 + 1000).dropFirst())
                    let qvalue = thousandths == 1000 ? "1" : "0." + decimals
                    let q = generator.bernoulli(0.5) ? "q" : "Q"
                    let weight = whitespace[generator.integer(in: 0 ..< whitespace.count)] + ";" + whitespace[generator.integer(in: 0 ..< whitespace.count)] + q + "=" + qvalue
                    written.insert(weight, at: generator.integer(in: 0 ... written.count))
                }
                elements.append(type + "/" + subtype + written.joined())
            }
            let fieldValue = ends[generator.integer(in: 0 ..< ends.count)]
                + elements.enumerated().map { index, element in (index == 0 ? "" : separators[generator.integer(in: 0 ..< separators.count)]) + element }.joined()
                + ends[generator.integer(in: 0 ..< ends.count)]

            let actual = try Accept(fieldValue)

            #expect(actual.preferences == expected, "\(fieldValue)")
        }
    }
}
