// Property tests of the qvalue grammar (RFC 9110 §12.4.2), read through Accept-Encoding: any
// weight serializes and parses back to itself, and any string of qvalue pieces parses exactly
// when a naive reference reading the ABNF accepts it, to the reference's thousandths.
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

@Suite("QualityValue: properties")
struct QualityValuePropertyTests {
    /// Pieces of qvalues and their near misses: both leading digits, a digit above them, other
    /// digits, the point, a sign and a letter. No space or comma: after a qvalue, those are the
    /// list's own syntax, which the field tests cover.
    static let pieces: [String] = ["0", "1", "2", "5", "9", "0", "0", ".", "-", "a"]

    @Test("Any weight from 0 through 1000 thousandths serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let thousandths = generator.bernoulli(0.2) ? 1000 : generator.integer(in: 0 ... 1000)
            let expected = try AcceptEncoding([AcceptEncoding.Preference(coding: .contentCoding(.gzip), quality: QualityValue(thousandths: thousandths))])

            let actual = try AcceptEncoding(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.preferences.map(\.quality.thousandths) == [thousandths])
        }
    }

    @Test("Any string of qvalue pieces parses exactly when a naive reading of the ABNF accepts it, to the same thousandths", .tags(.randomized))
    func againstReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        // qvalue = ( "0" [ "." 0*3DIGIT ] ) / ( "1" [ "." 0*3("0") ] ) (RFC 9110 §12.4.2), read
        // plainly: split at the first point, the whole part `0` or `1`, at most three digits
        // after it, only zeros after a `1`, the digits padded on the right to thousandths.
        func reference(_ qvalue: String) -> Int? {
            let parts = qvalue.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            guard let whole = parts.first, whole == "0" || whole == "1" else { return nil }
            let decimals = parts.count == 2 ? String(parts[1]) : ""
            guard decimals.count <= 3, decimals.allSatisfy({ ("0" ... "9").contains($0) }) else { return nil }
            if whole == "1" { return decimals.allSatisfy { $0 == "0" } ? 1000 : nil }
            return Int(String((decimals + "000").prefix(3)))
        }

        await propertyCheck(count: 2000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let qvalue = (0 ..< generator.integer(in: 0 ... 6)).map { _ in Self.pieces[generator.integer(in: 0 ..< Self.pieces.count)] }.joined()
            let expected = reference(qvalue)

            let actual = try? AcceptEncoding("gzip;q=\(qvalue)")

            #expect(actual?.preferences.map(\.quality.thousandths) == expected.map { [$0] }, "q=\(qvalue)")
        }
    }
}
