// Property test of WebLink.type: a value drawn from pieces around RFC 6838 §4.2's restricted-name
// reads as a MediaType exactly when a transliteration of `type-name "/" subtype-name` matches it.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Foundation
import Generators
import PropertyBased
import RESTService
import Sampling
import Testing
import URLMacro

@Suite("WebLink: type properties")
struct WebLinkHintsPropertyTests {
    /// Characters in and around restricted-name-chars: letters, digits, each allowed symbol, and
    /// token characters and others that aren't allowed.
    static let characters = Array("aZ09!#$&-^_.+/*%'|~ ;=")

    /// Whether `name` is a restricted-name (RFC 6838 §4.2), transliterated from the ABNF:
    /// `restricted-name-first *126restricted-name-chars`.
    static func isRestrictedName(_ name: Substring) -> Bool {
        let first = name.first.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false
        let rest = name.dropFirst().allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "!#$&-^_.+".contains($0)) }
        return first && rest && name.count <= 127
    }

    @Test("A type reads as a MediaType exactly when type-name/subtype-name matches it, with those names", .tags(.randomized))
    func typeMatchesGrammar() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let value = String((0 ..< generator.integer(in: 0 ... 8)).map { _ in Self.characters[generator.integer(in: 0 ..< Self.characters.count)] })
            let base = #URL("https://example.com/")
            let parts = value.split(separator: "/", omittingEmptySubsequences: false)
            let matches = parts.count == 2 && parts.allSatisfy(Self.isRestrictedName)
            let expected = matches ? try? MediaType(type: String(parts[0]), subtype: String(parts[1])) : nil
            let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

            let actual = try? WebLinks("</a>; rel=alternate; type=\"\(escaped)\"", context: base).links.first?.type

            #expect(actual == expected)
        }
    }
}
