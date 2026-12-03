// Property tests of RangesSpecifier: any range set serializes and parses back to itself, parses to
// the same ranges through any spelling RFC 9110 allows (optional whitespace, empty elements, any
// case, leading zeros), and reads each element as a naive reference does (the standard library's
// UInt64(_:) for the numbers, which gives nil past UInt64.max, and RFC 9110 §14.1.1's forms
// matched by splitting at the first `-`).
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

@Suite("RangesSpecifier: properties")
struct RangesSpecifierPropertyTests {
    /// Units that collide often: `bytes` in several cases and two others.
    static let units: [String] = ["bytes", "BYTES", "Bytes", "items", "x-unit"]
    /// Positions near the boundaries, 0 and UInt64.max, and small ones that collide.
    static let positions: [UInt64] = [0, 1, 9, 10, 499, 500, 1 << 32, .max - 1, .max]
    /// Other-ranges, none of which an int-range or suffix-range reads.
    static let otherRanges: [String] = ["a", "-", "a..b", "1-2-3", "x=y", "~!", "0x10-"]

    @Test("Any range set serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let unit = try RangeUnit(Self.units[generator.integer(in: 0 ..< Self.units.count)])
            let rangeSet: [RangeSpecifier] = (0 ..< generator.integer(in: 1 ... 5)).map { _ in
                let first = Self.positions[generator.integer(in: 0 ..< Self.positions.count)]
                let second = Self.positions[generator.integer(in: 0 ..< Self.positions.count)]
                switch generator.integer(in: 0 ... 3) {
                case 0: return .intRange(firstPosition: min(first, second), lastPosition: max(first, second))
                case 1: return .intRange(firstPosition: first, lastPosition: nil)
                case 2: return .suffixRange(suffixLength: first)
                default: return unit == .bytes ? .suffixRange(suffixLength: second) : .otherRange(Self.otherRanges[generator.integer(in: 0 ..< Self.otherRanges.count)])
                }
            }
            let expected = try RangesSpecifier(unit: unit, rangeSet: rangeSet)

            let actual = try RangesSpecifier(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.unit.name == unit.name)
            #expect(actual.rangeSet == rangeSet)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any range set, spelled any way RFC 9110 allows, parses to the same ranges", .tags(.randomized))
    func anySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let separators = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t"]
            let listEnds = ["", " ", ",", " , "]
            func zeros() -> String { String(repeating: "0", count: generator.integer(in: 0 ... 2)) }
            let ranges: [(spelling: String, range: RangeSpecifier)] = (0 ..< generator.integer(in: 1 ... 5)).map { _ in
                let first = Self.positions[generator.integer(in: 0 ..< Self.positions.count)]
                let second = Self.positions[generator.integer(in: 0 ..< Self.positions.count)]
                switch generator.integer(in: 0 ... 2) {
                case 0: return ("\(zeros())\(min(first, second))-\(zeros())\(max(first, second))", .intRange(firstPosition: min(first, second), lastPosition: max(first, second)))
                case 1: return ("\(zeros())\(first)-", .intRange(firstPosition: first, lastPosition: nil))
                default: return ("-\(zeros())\(first)", .suffixRange(suffixLength: first))
                }
            }
            let expected = ranges.map(\.range)
            let fieldValue = ends[generator.integer(in: 0 ..< ends.count)]
                + ["bytes", "BYTES", "Bytes"][generator.integer(in: 0 ... 2)] + "="
                + listEnds[generator.integer(in: 0 ..< listEnds.count)]
                + ranges.enumerated().map { index, range in (index == 0 ? "" : separators[generator.integer(in: 0 ..< separators.count)]) + range.spelling }.joined()
                + listEnds[generator.integer(in: 0 ..< listEnds.count)]
                + ends[generator.integer(in: 0 ..< ends.count)]

            let actual = try RangesSpecifier(fieldValue)

            #expect(actual.unit == .bytes, "\(fieldValue)")
            #expect(actual.rangeSet == expected, "\(fieldValue)")
        }
    }

    @Test("Any element of digits, hyphens and letters reads as a naive reference reads it, and a number past UInt64.max throws", .tags(.randomized))
    func elementsMatchReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        // Pieces whose numbers straddle UInt64.max (18446744073709551615).
        let pieces = ["0", "1", "9", "-", "a", "18446744073709551615", "18446744073709551616", "99999999999999999999", "00"]

        // The naive reference: an element is `digits "-" digits` with at least one side present,
        // split at its first `-`; a side past UInt64.max, or a last position less than the first,
        // fails; anything else is an other-range.
        enum Reading: Equatable {
            case range(RangeSpecifier)
            case invalid
        }
        func reference(_ element: String) -> Reading {
            let isDigits: (Substring) -> Bool = { $0.unicodeScalars.allSatisfy { ("0" ... "9").contains($0) } }
            guard let hyphen = element.firstIndex(of: "-") else { return .range(.otherRange(element)) }
            let first = element[..<hyphen]
            let last = element[element.index(after: hyphen)...]
            guard isDigits(first), isDigits(last), !(first.isEmpty && last.isEmpty) else { return .range(.otherRange(element)) }
            if first.isEmpty { return UInt64(last).map { .range(.suffixRange(suffixLength: $0)) } ?? .invalid }
            guard let firstPosition = UInt64(first) else { return .invalid }
            if last.isEmpty { return .range(.intRange(firstPosition: firstPosition, lastPosition: nil)) }
            guard let lastPosition = UInt64(last), lastPosition >= firstPosition else { return .invalid }
            return .range(.intRange(firstPosition: firstPosition, lastPosition: lastPosition))
        }

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let element = (0 ..< generator.integer(in: 1 ... 4)).map { _ in pieces[generator.integer(in: 0 ..< pieces.count)] }.joined()
            let expected = reference(element)

            let actual: Reading = (try? RangesSpecifier("items=\(element)")).map { .range($0.rangeSet[0]) } ?? .invalid

            #expect(actual == expected, "\(element)")
        }
    }
}
