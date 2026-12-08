// Property tests of AcceptEncoding: any list of codings and weights serializes and parses back to
// itself, parses to the same preferences through any spelling RFC 9110 allows (optional
// whitespace, empty elements, any case, the q in either case, a weight of 1 written or not,
// trailing zeros), reads `identity` in any case and `*` as the codings RFC 9110 §12.5.3 reserves
// them for and every other token as a content coding, and compares codings as a naive reference
// does (lowercase, then x-gzip read as gzip and x-compress as compress, RFC 9110 §8.4.1.1 and
// §8.4.1.3).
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
    /// Characters a drawn coding may hold: few, so codings collide often, in both cases, with `*`
    /// and tchar's symbols.
    static let codingCharacters: [Character] = Array("gzipGZIP*!~-.09")
    /// Codings that collide often or are reserved: `identity` and `*`, the registered codings and
    /// their aliases in both cases, and tokens that only start like a reserved one.
    static let namedCodings: [String] = [
        "identity", "IDENTITY", "Identity", "*", "gzip", "GZIP", "x-gzip", "X-Gzip", "compress", "x-compress", "X-COMPRESS", "deflate",
        "x-deflate", "*x", "identityx",
    ]

    @Test("Any list of codings and weights serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let codings: [AcceptEncoding.Coding] = try (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                switch generator.integer(in: 0 ... 5) {
                case 0: return .identity
                case 1: return .any
                case 2, 3: return try .contentCoding(ContentCoding(Self.namedCodings[generator.integer(in: 0 ..< Self.namedCodings.count)]))
                default:
                    let name = String((0 ..< generator.integer(in: 1 ... 4)).map { _ in Self.codingCharacters[generator.integer(in: 0 ..< Self.codingCharacters.count)] })
                    return try .contentCoding(ContentCoding(name))
                }
            }
            let thousandths = codings.map { _ in generator.bernoulli(0.3) ? 1000 : generator.integer(in: 0 ... 1000) }
            let expected = try AcceptEncoding(zip(codings, thousandths).map { try AcceptEncoding.Preference(coding: $0, quality: QualityValue(thousandths: $1)) })

            let actual = try AcceptEncoding(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.hashValue == expected.hashValue)
            #expect(actual.preferences.map(\.coding) == codings)
            #expect(actual.preferences.map(\.quality.thousandths) == thousandths)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any list of codings and weights, spelled any way RFC 9110 allows, parses to the same preferences", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        // The reference reading of `codings` (RFC 9110 §12.5.3): `identity` in any case, `*`, or
        // a content coding named as written. Every name drawn is ASCII, so lowercased() lowercases
        // only ASCII letters.
        func reference(_ name: String) -> String {
            switch name.lowercased() {
            case "identity": "identity"
            case "*": "*"
            default: "content coding \(name)"
            }
        }
        func reading(_ coding: AcceptEncoding.Coding) -> String {
            switch coding {
            case .identity: "identity"
            case .any: "*"
            case let .contentCoding(contentCoding): "content coding \(contentCoding.name)"
            }
        }

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let names = (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                generator.bernoulli(0.5)
                    ? Self.namedCodings[generator.integer(in: 0 ..< Self.namedCodings.count)]
                    : String((0 ..< generator.integer(in: 1 ... 4)).map { _ in Self.codingCharacters[generator.integer(in: 0 ..< Self.codingCharacters.count)] })
            }
            let codings: [AcceptEncoding.Coding] = try names.map { try .contentCoding(ContentCoding($0)) }
            let thousandths = names.map { _ in generator.bernoulli(0.3) ? 1000 : generator.integer(in: 0 ... 1000) }
            let whitespace = ["", "", " ", "\t", " \t "]
            let separators = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t", ",", " , "]
            let elements = zip(names, thousandths).map { name, weight in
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
                return name + written
            }
            let fieldValue = ends[generator.integer(in: 0 ..< ends.count)]
                + elements.enumerated().map { index, element in (index == 0 ? "" : separators[generator.integer(in: 0 ..< separators.count)]) + element }.joined()
                + ends[generator.integer(in: 0 ..< ends.count)]
            let expectedReadings = names.map(reference)

            let actual = try AcceptEncoding(fieldValue)

            #expect(actual.preferences.map(\.coding) == codings, "\(fieldValue)")
            #expect(actual.preferences.map { reading($0.coding) } == expectedReadings, "\(fieldValue)")
            #expect(actual.preferences.map(\.quality.thousandths) == thousandths, "\(fieldValue)")
        }
    }

    @Test("Two codings are equal exactly when a naive reference says, and equal codings hash alike", .tags(.randomized))
    func equalityMatchesReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        // Every coding drawn is ASCII, so lowercased() lowercases only ASCII letters.
        func reference(_ name: String) -> String {
            let lowercased = name.lowercased()
            return ["x-gzip": "gzip", "x-compress": "compress"][lowercased] ?? lowercased
        }

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let first = Self.namedCodings[generator.integer(in: 0 ..< Self.namedCodings.count)]
            let second = Self.namedCodings[generator.integer(in: 0 ..< Self.namedCodings.count)]
            let expected = reference(first) == reference(second)
            let sut = try AcceptEncoding(first).preferences
            let other = try AcceptEncoding(second).preferences

            let actual = sut == other

            #expect(actual == expected, "\(first) and \(second)")
            #expect(!actual || sut.map(\.hashValue) == other.map(\.hashValue), "\(first) and \(second)")
        }
    }
}
