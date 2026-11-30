// Property tests of RateLimit and RateLimitPolicy: any value serializes and parses back to itself,
// and a value spelled from a naive model, with each identifier as a Token or a String, its
// parameters in any order among unknown ones, and any whitespace RFC 9651 allows, parses to what
// the model says, malformed RateLimit-Policy items left out.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Sampling
import Testing

@Suite("RateLimit: properties")
struct RateLimitPropertyTests {
    /// Characters an identifier may hold: token characters, a space, and the two a String escapes.
    static let identifierCharacters: [Character] = Array("aZz09*-._~:/ \"\\!#$%&'+^`|")
    /// Integers around the bounds that matter: zero, one, and the largest a Structured Field holds.
    static let integers: [UInt64] = [0, 1, 59, 60, 86_400, 999_999_999_999_998, 999_999_999_999_999]

    @Test("Any RateLimit serializes and parses back to the same value, and serializes the same way again", .tags(.randomized))
    func rateLimitRoundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let limits = (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                (
                    (0 ..< generator.integer(in: 0 ... 6)).map { _ in generator.integer(in: 0 ..< Self.identifierCharacters.count) },
                    generator.integer(in: 0 ..< Self.integers.count),
                    generator.integer(in: 0 ..< Self.integers.count),
                    generator.integer(in: 0 ..< Self.integers.count),
                    (0 ..< generator.integer(in: 0 ... 7)).map { _ in generator.integer(in: 0 ... 255) },
                    (0 ..< 3).map { _ in generator.bernoulli(0.5) }
                )
            }
            let expected = RateLimit(try limits.map { name, available, window, cost, bytes, presence in
                try ServiceLimit(
                    policy: QuotaPolicy.Identifier(String(name.map { Self.identifierCharacters[$0] })),
                    availableQuota: Self.integers[available],
                    effectiveWindow: presence[0] ? .seconds(Self.integers[window]) : nil,
                    partitionKey: presence[1] ? Data(bytes.map(UInt8.init)) : nil,
                    cost: presence[2] ? Self.integers[cost] : nil
                )
            })

            let actual = try RateLimit(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any RateLimitPolicy serializes and parses back to the same value, and serializes the same way again", .tags(.randomized))
    func rateLimitPolicyRoundTrip() async throws {
        let units: [QuotaPolicy.QuotaUnit] = [.requests, .contentBytes, .concurrentRequests, try QuotaPolicy.QuotaUnit("acme \"tokens\"")]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let policies = (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                (
                    (0 ..< generator.integer(in: 0 ... 6)).map { _ in generator.integer(in: 0 ..< Self.identifierCharacters.count) },
                    generator.integer(in: 0 ..< Self.integers.count),
                    generator.integer(in: 0 ..< units.count),
                    generator.integer(in: 0 ..< Self.integers.count),
                    (0 ..< generator.integer(in: 0 ... 7)).map { _ in generator.integer(in: 0 ... 255) },
                    (0 ..< 2).map { _ in generator.bernoulli(0.5) }
                )
            }
            let expected = RateLimitPolicy(try policies.map { name, quota, unit, window, bytes, presence in
                try QuotaPolicy(
                    QuotaPolicy.Identifier(String(name.map { Self.identifierCharacters[$0] })),
                    quota: Self.integers[quota],
                    quotaUnit: units[unit],
                    // A window is at least a second.
                    window: presence[0] ? .seconds(max(1, Self.integers[window])) : nil,
                    partitionKey: presence[1] ? Data(bytes.map(UInt8.init)) : nil
                )
            })

            let actual = try RateLimitPolicy(expected.fieldValue)

            #expect(actual == expected)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("A RateLimit spelled any way RFC 9651 allows, among unknown parameters, parses to the model's service limits", .tags(.randomized))
    func rateLimitAnySpelling() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let names = ["day", "Day", "my policy", "a*b"]
            let limits = (0 ..< generator.integer(in: 1 ... 4)).map { _ in
                (
                    generator.integer(in: 0 ..< names.count),
                    generator.integer(in: 0 ..< Self.integers.count),
                    generator.integer(in: 0 ..< Self.integers.count),
                    generator.bernoulli(0.5),
                    (0 ..< 6).map { _ in generator.integer(in: 0 ... 99) }
                )
            }
            var expectedLimits: [ServiceLimit] = []
            var members: [String] = []
            for (nameIndex, available, window, hasWindow, spelling) in limits {
                let name = names[nameIndex]
                let availableQuota = Self.integers[available]
                let seconds = Self.integers[window]
                expectedLimits.append(try ServiceLimit(policy: QuotaPolicy.Identifier(name), availableQuota: availableQuota, effectiveWindow: hasWindow ? .seconds(seconds) : nil))
                // A name with a space is only a String; the others are written either way.
                let identifier = name.contains(" ") || spelling[0] % 2 == 0 ? "\"\(name)\"" : name
                let spaces = String(repeating: " ", count: spelling[1] % 3)
                var parameters = ["acme=?1", "q=\"x\"", "r=1.5"]
                if hasWindow { parameters.insert("w=\(seconds)", at: spelling[4] % (parameters.count + 1)) }
                parameters.insert("a=\(availableQuota)", at: spelling[3] % (parameters.count + 1))
                // A stale a before the real one is overwritten, as the last value wins.
                if spelling[2] % 4 == 0 { parameters.insert("a=7", at: 0) }
                members.append(identifier + parameters.map { ";\(spaces)\($0)" }.joined())
            }
            let separators = [",", ", ", " ,\t", "\t,  "]
            var fieldValue = String(repeating: " ", count: limits.count % 2)
            for (index, member) in members.enumerated() {
                if index > 0 { fieldValue += separators[limits[index].4[5] % separators.count] }
                fieldValue += member
            }
            fieldValue += String(repeating: " ", count: limits[0].4[1] % 2)
            let expected = RateLimit(expectedLimits)

            let actual = try RateLimit(fieldValue)

            #expect(actual == expected)
        }
    }

    @Test("A RateLimit-Policy keeps exactly the items the model says are well-formed, in order", .tags(.randomized))
    func rateLimitPolicyDropsMalformedItems() async {
        // Each parameter set and whether §2.1 makes the item malformed.
        let parameterSets: [(parameters: String, quota: UInt64?, window: Int64?)] = [
            (";q=5", 5, nil), (";q=5;w=60", 5, 60), (";w=60;q=0;burst=9", 0, 60), (";q=1;w=1", 1, 1),
            (";w=60", nil, nil), (";q=-1", nil, nil), (";q=5;w=0", nil, nil), (";q=5;qu=requests", nil, nil),
            (";q=5;pk=abc", nil, nil), (";q=1.5", nil, nil), (";q=-1;q=3", 3, nil), (";q=3;w=-1;w=2", 3, 2),
        ]

        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let choices = (0 ..< generator.integer(in: 0 ... 6)).map { _ in generator.integer(in: 0 ..< parameterSets.count) }
            let fieldValue = choices.enumerated().map { index, choice in "p\(index)\(parameterSets[choice].parameters)" }.joined(separator: ", ")
            let expected = RateLimitPolicy(try choices.enumerated().compactMap { index, choice in
                let set = parameterSets[choice]
                guard let quota = set.quota else { return nil }
                return try QuotaPolicy(QuotaPolicy.Identifier("p\(index)"), quota: quota, window: set.window.map { .seconds($0) })
            })

            let actual = try RateLimitPolicy(fieldValue)

            #expect(actual == expected)
        }
    }
}
