// Property tests of Server: any value built from products and comments serializes and parses
// back to itself, and reads as the same User-Agent value does, as both fields have the grammar
// `product *( RWS ( product / comment ) )` (RFC 9110 §10.1.5, §10.2.4).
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

@Suite("Server: properties")
struct ServerPropertyTests {
    static let tokens: [String] = ["CERN", "3.0", "nginx", "1.27.0", "a", "!#$%&'*+-.^_`|~"]
    static let commentPieces: [String] = ["Unix", " ", "\t", ";", "(", ")", "\\", "\u{E9}"]
    /// Pieces of a field value, valid or not: tokens, `/`, whitespace, parentheses, backslashes,
    /// commas, quotes and control characters.
    static let pieces: [String] = ["CERN", "3.0", "/", " ", "\t", "(", ")", "\\", ",", "\"", "x", "\u{01}", "\u{E9}"]

    @Test("Any value built from products and comments serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            func product() throws -> Product {
                let name = Self.tokens[generator.integer(in: 0 ..< Self.tokens.count)]
                let version = generator.bernoulli(0.5) ? Self.tokens[generator.integer(in: 0 ..< Self.tokens.count)] : nil
                return try Product(name: name, version: version)
            }
            let first = try product()
            let rest: [ProductOrComment] = try (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                guard generator.bernoulli(0.5) else { return .product(try product()) }
                return .comment((0 ..< generator.integer(in: 0 ... 4)).map { _ in Self.commentPieces[generator.integer(in: 0 ..< Self.commentPieces.count)] }.joined())
            }
            let expected = try Server(first, rest)

            let actual = try Server(expected.fieldValue)

            #expect(actual == expected, "\(expected.fieldValue)")
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }

    @Test("Any string of grammar pieces reads as a Server exactly when it reads as a User-Agent, to the same elements", .tags(.randomized))
    func agreesWithUserAgent() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let fieldValue = (0 ..< generator.integer(in: 0 ... 8)).map { _ in Self.pieces[generator.integer(in: 0 ..< Self.pieces.count)] }.joined()
            let expected = (try? UserAgent(fieldValue))?.elements

            let actual = (try? Server(fieldValue))?.elements

            #expect(actual == expected, "\(fieldValue)")
        }
    }
}
