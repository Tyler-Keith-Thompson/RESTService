// Property tests of Location: a relative reference built from the pieces of RFC 3986's path,
// query and fragment grammar resolves as a naive transliteration of RFC 3986 §5.2 says, and any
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

@Suite("Location: properties")
struct LocationPropertyTests {
    /// Pieces of a relative reference: segments, dot segments, delimiters, a percent-encoded
    /// octet and sub-delims. No colon, so the reference never starts with a scheme.
    static let pieces = ["a", "b", ".", "..", "/", "?", "#", "%41", ";", "=", ",", "@", "!", "~", "g.", "..g"]
    /// Bases with and without a path, query, fragment, userinfo and port.
    static let bases = ["http://a/b/c/d;p?q", "http://a", "https://h/x/", "http://a/b/c/d;p?q#f", "http://u@a:8/b", "https://h/x/y/"]

    /// What a reference starts with: nothing (a relative reference), an authority, or a scheme
    /// and an authority. The pieces after one of the latter two start with `/`, so they are the
    /// path.
    static let prefixes = ["", "//h", "http://h", "https://x:9"]

    @Test("A reference, relative or with an authority or a scheme, resolves as RFC 3986 §5.2 says", .tags(.randomized))
    func resolvesAsRFC3986Says() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let pieces = (0 ..< generator.integer(in: 0 ... 7)).map { _ in generator.integer(in: 0 ..< Self.pieces.count) }
            let baseIndex = generator.integer(in: 0 ..< Self.bases.count)
            let prefix = Self.prefixes[generator.integer(in: 0 ..< Self.prefixes.count)]
            let path = pieces.map { Self.pieces[$0] }.joined()
            let referenceText = prefix.isEmpty ? path : prefix + "/" + path
            // A relative reference whose pieces start with `//` brings an authority made of the
            // pieces, which may hold a userinfo an http URL refuses, and a fragment can't hold a
            // second `#`.
            guard !(prefix.isEmpty && path.hasPrefix("//")), referenceText.count(where: { $0 == "#" }) < 2 else { return }
            let baseText = Self.bases[baseIndex]
            let base = try #require(URL(string: baseText))
            let expected = Self.resolve(referenceText, against: baseText)

            let actual = try Location(referenceText, context: base)

            #expect(actual.url.absoluteString == expected)
        }
    }

    @Test("Any value that parses serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let pieces = (0 ..< generator.integer(in: 0 ... 7)).map { _ in generator.integer(in: 0 ..< Self.pieces.count) }
            let baseIndex = generator.integer(in: 0 ..< Self.bases.count)
            let base = try #require(URL(string: Self.bases[baseIndex]))
            guard let expected = try? Location(pieces.map { Self.pieces[$0] }.joined(), context: base) else { return }

            let actual = try Location(expected.fieldValue, context: base)

            #expect(actual == expected)
        }
    }

    /// A URI-reference's five components, as RFC 3986 Appendix B reads them.
    struct Components {
        var scheme: String?
        var authority: String?
        var path: String
        var query: String?
        var fragment: String?

        /// The components of `text`, split as Appendix B's regular expression splits it.
        init(_ text: String) {
            var rest = Substring(text)
            if let colon = rest.firstIndex(of: ":"), !rest[..<colon].isEmpty, !rest[..<colon].contains(where: { "/?#".contains($0) }) {
                scheme = String(rest[..<colon])
                rest = rest[rest.index(after: colon)...]
            }
            if let hash = rest.firstIndex(of: "#") {
                fragment = String(rest[rest.index(after: hash)...])
                rest = rest[..<hash]
            }
            if let question = rest.firstIndex(of: "?") {
                query = String(rest[rest.index(after: question)...])
                rest = rest[..<question]
            }
            if rest.hasPrefix("//") {
                let afterSlashes = rest.dropFirst(2)
                let end = afterSlashes.firstIndex(of: "/") ?? afterSlashes.endIndex
                authority = String(afterSlashes[..<end])
                rest = afterSlashes[end...]
            }
            path = String(rest)
        }
    }

    /// RFC 3986 §5.2.2 to §5.3, transliterated: `reference` resolved against `base`.
    static func resolve(_ reference: String, against base: String) -> String {
        let r = Components(reference)
        let b = Components(base)
        var t = Components("")
        if r.scheme != nil {
            t = r
            t.path = removeDotSegments(r.path)
        } else if r.authority != nil {
            t = r
            t.scheme = b.scheme
            t.path = removeDotSegments(r.path)
        } else {
            t.scheme = b.scheme
            t.authority = b.authority
            if r.path.isEmpty {
                t.path = b.path
                t.query = r.query ?? b.query
            } else {
                if r.path.hasPrefix("/") {
                    t.path = removeDotSegments(r.path)
                } else if b.authority != nil, b.path.isEmpty {
                    t.path = removeDotSegments("/" + r.path)
                } else {
                    let directory = b.path.lastIndex(of: "/").map { String(b.path[...$0]) } ?? ""
                    t.path = removeDotSegments(directory + r.path)
                }
                t.query = r.query
            }
        }
        t.fragment = r.fragment
        var result = ""
        if let scheme = t.scheme { result += scheme + ":" }
        if let authority = t.authority { result += "//" + authority }
        result += t.path
        if let query = t.query { result += "?" + query }
        if let fragment = t.fragment { result += "#" + fragment }
        return result
    }

    /// RFC 3986 §5.2.4's remove_dot_segments, step by step.
    static func removeDotSegments(_ path: String) -> String {
        var input = Substring(path)
        var output = ""
        func removeLastSegment() {
            output = output.lastIndex(of: "/").map { String(output[..<$0]) } ?? ""
        }
        while !input.isEmpty {
            if input.hasPrefix("../") {
                input = input.dropFirst(3)
            } else if input.hasPrefix("./") {
                input = input.dropFirst(2)
            } else if input.hasPrefix("/./") {
                input = input.dropFirst(2)
            } else if input == "/." {
                input = "/"
            } else if input.hasPrefix("/../") {
                input = input.dropFirst(3)
                removeLastSegment()
            } else if input == "/.." {
                input = "/"
                removeLastSegment()
            } else if input == "." || input == ".." {
                input = ""
            } else {
                let searchStart = input.first == "/" ? input.index(after: input.startIndex) : input.startIndex
                let end = input[searchStart...].firstIndex(of: "/") ?? input.endIndex
                output += input[..<end]
                input = input[end...]
            }
        }
        return output
    }
}
