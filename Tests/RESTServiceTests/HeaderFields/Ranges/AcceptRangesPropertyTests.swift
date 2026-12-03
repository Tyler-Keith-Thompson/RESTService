// Property tests of AcceptRanges: any list of units serializes and parses back to itself, parses to
// the same units through any spelling RFC 9110 allows (optional whitespace, empty elements), and
// compares as a naive reference does (each unit lowercased, in order, RFC 9110 §14.1).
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

@Suite("AcceptRanges: properties")
struct AcceptRangesPropertyTests {
    /// Units that collide often: `bytes` and `none` in several cases, and tokens with tchar's
    /// symbols.
    static let units: [String] = ["bytes", "BYTES", "Bytes", "none", "NONE", "items", "!~", "a.9"]

    @Test("Any list of units serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let names = (0 ..< generator.integer(in: 1 ... 5)).map { _ in Self.units[generator.integer(in: 0 ..< Self.units.count)] }
            let expected = try AcceptRanges(names.map { try RangeUnit($0) })

            let actual = try AcceptRanges(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.units.map(\.name) == names)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any list of units, spelled any way RFC 9110 allows, parses to the same units", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let names = (0 ..< generator.integer(in: 1 ... 5)).map { _ in Self.units[generator.integer(in: 0 ..< Self.units.count)] }
            let separators = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t", ",", " , "]
            let fieldValue = ends[generator.integer(in: 0 ..< ends.count)]
                + names.enumerated().map { index, name in (index == 0 ? "" : separators[generator.integer(in: 0 ..< separators.count)]) + name }.joined()
                + ends[generator.integer(in: 0 ..< ends.count)]

            let actual = try AcceptRanges(fieldValue)

            #expect(actual.units.map(\.name) == names, "\(fieldValue)")
        }
    }

    @Test("Two lists are equal exactly when a naive reference says, and equal lists hash alike", .tags(.randomized))
    func equalityMatchesReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Short lists, so equal ones are common.
            let first = (0 ..< generator.integer(in: 1 ... 2)).map { _ in Self.units[generator.integer(in: 0 ..< Self.units.count)] }
            let second = (0 ..< generator.integer(in: 1 ... 2)).map { _ in Self.units[generator.integer(in: 0 ..< Self.units.count)] }
            // Every unit drawn is ASCII, so lowercased() lowercases only ASCII letters.
            let expected = first.map { $0.lowercased() } == second.map { $0.lowercased() }
            let sut = try AcceptRanges(first.map { try RangeUnit($0) })
            let other = try AcceptRanges(second.map { try RangeUnit($0) })

            let actual = sut == other

            #expect(actual == expected, "\(first) and \(second)")
            #expect(!actual || sut.hashValue == other.hashValue, "\(first) and \(second)")
        }
    }
}
