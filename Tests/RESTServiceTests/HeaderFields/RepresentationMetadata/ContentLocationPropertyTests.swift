// Property tests of ContentLocation: a reference built from the pieces of RFC 3986's grammar
// reads exactly when it has no `#` and Location reads it, to the URL Location resolves it to, as
// RFC 9110 §8.7's absolute-URI / partial-URI is a URI-reference without a fragment (§4.1); and any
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

@Suite("ContentLocation: properties")
struct ContentLocationPropertyTests {
    /// Pieces of a reference: a scheme, an authority, segments, dot segments, delimiters, a
    /// percent-encoded octet, sub-delims, a `#`, and characters RFC 3986 doesn't allow.
    static let pieces = ["https:", "urn:", "//h", "a", "b", ".", "..", "/", "?", "#", "%41", ";", "=", ",", "@", "!", "~", " ", "%", "{"]
    /// Bases with and without a path, query, fragment, userinfo and port.
    static let bases = ["http://a/b/c/d;p?q", "http://a", "https://h/x/", "http://a/b/c/d;p?q#f", "http://u@a:8/b", "https://h/x/y/"]

    @Test("A reference reads exactly when it has no fragment and Location reads it, to the same URL", .tags(.randomized))
    func matchesLocationWithoutFragment() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let reference = (0 ..< generator.integer(in: 0 ... 6)).map { _ in Self.pieces[generator.integer(in: 0 ..< Self.pieces.count)] }.joined()
            let base = try #require(URL(string: Self.bases[generator.integer(in: 0 ..< Self.bases.count)]))
            let location = try? Location(reference, context: base)
            let expected = reference.contains("#") ? nil : location
            let expectedURL = expected?.url
            let expectedReference = expected?.reference

            let actual = try? ContentLocation(reference, context: base)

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
            guard let expected = try? ContentLocation(reference, context: base) else { return }

            let actual = try ContentLocation(expected.fieldValue, context: base)

            #expect(actual == expected)
            #expect(actual.fieldValue == expected.fieldValue)
        }
    }
}
