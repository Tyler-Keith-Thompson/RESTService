// Property tests of Age: any age serializes and parses back to itself, and a list of members built
// from digits and other text reads as a naive reference reads RFC 9111 §5.1: split at the commas,
// empty members before the first skipped, the first member's spaces and tabs trimmed, then its
// digits read as the standard library's UInt64 reads them, capped at 2^31 (§1.2.2).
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

@Suite("Age: properties")
struct AgePropertyTests {
    @Test("Any age through 2^31 serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let seconds = UInt64(generator.integer(in: 0 ... 2_147_483_648))
            let expected = Age(seconds: seconds)

            let actual = try? Age(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual?.seconds == seconds)
        }
    }

    @Test("A list of members parses as the reference reads its first member", .tags(.randomized))
    func firstMemberMatchesReference() async {
        let pieces = ["0", "7", "60", "0099", "99999999999999999999", "-1", "1.5", "abc", " ", "\t", "", "1 2"]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        func reference(_ fieldValue: String) -> Age? {
            let members = fieldValue.split(separator: ",", omittingEmptySubsequences: false).map { member in
                String(member.drop { $0 == " " || $0 == "\t" }.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
            }
            guard let first = members.first(where: { !$0.isEmpty }) else { return nil }
            guard first.unicodeScalars.allSatisfy({ ("0" ... "9").contains($0) }) else { return nil }
            return Age(seconds: min(UInt64(first) ?? .max, 2_147_483_648))
        }

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let members = (0 ..< generator.integer(in: 0 ... 4)).map { _ in
                (0 ..< generator.integer(in: 1 ... 2)).map { _ in pieces[generator.integer(in: 0 ..< pieces.count)] }.joined()
            }
            let fieldValue = members.joined(separator: generator.bernoulli(0.5) ? ", " : ",")
            let expected = reference(fieldValue)

            let actual = try? Age(fieldValue)

            #expect(actual == expected, "\(fieldValue.debugDescription)")
        }
    }
}
