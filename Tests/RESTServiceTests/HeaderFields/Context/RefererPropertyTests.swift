// Property tests of Referer: a reference built from the pieces of RFC 3986's grammar reads exactly
// when ContentLocation reads it and it has no userinfo, to the same URL, as both fields are
// `absolute-URI / partial-URI` (RFC 9110 §8.7, §10.1.3) and §10.1.3 forbids a userinfo; and any
// value that parses serializes and parses back to itself.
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

@Suite("Referer: properties")
struct RefererPropertyTests {
    /// Pieces of a reference: schemes, authorities with and without a userinfo, segments, dot
    /// segments, delimiters, a percent-encoded octet, a `#`, and characters RFC 3986 doesn't allow.
    static let pieces = ["https:", "ftp:", "about:", "//h", "//u@h", "a", "blank", ".", "..", "/", "?", "#", "%41", ";", "=", "@", "!", " ", "%", "{"]
    static let bases = ["http://a/b/c/d;p?q", "https://h/x/", "http://u@a:8/b", "https://h/x/y/"]

    @Test("A reference reads exactly when Content-Location reads it and it has no userinfo, to the same URL", .tags(.randomized))
    func matchesContentLocation() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let reference = (0 ..< generator.integer(in: 0 ... 6)).map { _ in Self.pieces[generator.integer(in: 0 ..< Self.pieces.count)] }.joined()
            let base = try #require(URL(string: Self.bases[generator.integer(in: 0 ..< Self.bases.count)]))
            let contentLocation = try? ContentLocation(reference, context: base)
            // RFC 3986 Appendix B: an optional scheme, `[^:/?#]+:`, then an authority when `//`
            // comes next, up to the next `/`, `?` or `#`; a userinfo is an `@` in the authority.
            let schemeEnd = reference.prefix { !"/?#".contains($0) }.firstIndex(of: ":").map { reference.index(after: $0) } ?? reference.startIndex
            let afterScheme = reference[schemeEnd...]
            let authority = afterScheme.hasPrefix("//") ? afterScheme.dropFirst(2).prefix { !"/?#".contains($0) } : nil
            let hasUserinfo = authority?.contains("@") ?? false
            let expected = hasUserinfo ? nil : contentLocation
            let expectedURL = expected?.url
            let expectedReference = expected?.reference

            let actual = try? Referer(reference, context: base)

            #expect(actual?.url == expectedURL, "\(reference) against \(base)")
            #expect(actual?.reference == expectedReference, "\(reference) against \(base)")
        }
    }

    @Test("Any value that parses serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let reference = (0 ..< generator.integer(in: 0 ... 6)).map { _ in Self.pieces[generator.integer(in: 0 ..< Self.pieces.count)] }.joined()
            let base = try #require(URL(string: Self.bases[generator.integer(in: 0 ..< Self.bases.count)]))
            guard let expected = try? Referer(reference, context: base) else { return }

            let actual = try Referer(expected.fieldValue, context: base)

            #expect(actual == expected)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }
}
