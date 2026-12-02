// Property tests of ContentEncoding: any list of codings serializes and parses back to itself,
// parses to the same codings through any spelling RFC 9110 allows (optional whitespace, empty
// elements, any case), and compares as a naive reference does (lowercase, then x-gzip read as gzip
// and x-compress as compress, RFC 9110 §8.4.1.1 and §8.4.1.3).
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

@Suite("ContentEncoding: properties")
struct ContentEncodingPropertyTests {
    /// Codings that collide often: the registered ones and their aliases in both cases, and
    /// tokens with tchar's symbols.
    static let codings: [String] = ["gzip", "GZIP", "x-gzip", "X-Gzip", "compress", "x-compress", "X-COMPRESS", "deflate", "x-deflate", "br", "!~", "a.9"]

    @Test("Any list of codings serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let names = (0 ..< generator.integer(in: 0 ... 5)).map { _ in Self.codings[generator.integer(in: 0 ..< Self.codings.count)] }
            let expected = try ContentEncoding(names.map { try ContentCoding($0) })

            let actual = try ContentEncoding(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.codings.map(\.name) == names)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any list of codings, spelled any way RFC 9110 allows, parses to the same codings", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let names = (0 ..< generator.integer(in: 0 ... 5)).map { _ in Self.codings[generator.integer(in: 0 ..< Self.codings.count)] }
            let separators = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t", ",", " , "]
            let fieldValue = ends[generator.integer(in: 0 ..< ends.count)]
                + names.enumerated().map { index, name in (index == 0 ? "" : separators[generator.integer(in: 0 ..< separators.count)]) + name }.joined()
                + ends[generator.integer(in: 0 ..< ends.count)]

            let actual = try ContentEncoding(fieldValue)

            #expect(actual.codings.map(\.name) == names, "\(fieldValue)")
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
            let first = Self.codings[generator.integer(in: 0 ..< Self.codings.count)]
            let second = Self.codings[generator.integer(in: 0 ..< Self.codings.count)]
            let expected = reference(first) == reference(second)
            let sut = try ContentCoding(first)
            let other = try ContentCoding(second)

            let actual = sut == other

            #expect(actual == expected, "\(first) and \(second)")
            #expect(!actual || sut.hashValue == other.hashValue, "\(first) and \(second)")
        }
    }
}
