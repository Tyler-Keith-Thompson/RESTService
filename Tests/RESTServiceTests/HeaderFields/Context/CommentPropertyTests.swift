// Property tests of the comment rule (RFC 9110 §5.6.5), reached through User-Agent: any comment
// text serializes and parses back to itself; and a comment strung from ctext, quoted-pairs and
// nested comments up to 32 deep reads as a naive reference reads it (each quoted-pair as the
// character after the backslash, nested parentheses kept), while one nested deeper throws.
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

@Suite("Comment: properties")
struct CommentPropertyTests {
    /// Characters a comment's text may hold: ctext, the three a comment escapes, and characters
    /// beyond ASCII.
    static let characters: [String] = ["a", "Z", "0", " ", "\t", ";", ",", "\"", "/", "~", "(", ")", "\\", "\u{E9}", "\u{1F600}"]
    /// Pieces of a comment's inside: ctext runs, quoted-pairs, and the opening and closing of a
    /// nested comment.
    static let ctext: [String] = ["a", "b c", "\t", ";", "\u{E9}", "\"", "!~"]
    static let quotedPairs: [String] = ["\\(", "\\)", "\\\\", "\\a", "\\ ", "\\\t", "\\\""]

    @Test("Any comment text serializes and parses back to itself", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let text = (0 ..< generator.integer(in: 0 ... 10)).map { _ in Self.characters[generator.integer(in: 0 ..< Self.characters.count)] }.joined()
            let expectedRest: [ProductOrComment] = [.comment(text)]
            let sut = try UserAgent(Product(name: "a"), expectedRest)

            let actual = try UserAgent(sut.fieldValue)

            #expect(actual.rest == expectedRest, "\(sut.fieldValue)")
        }
    }

    @Test("A comment of ctext, quoted-pairs and nested comments reads as the reference reads it, and throws past 32 deep", .tags(.randomized))
    func matchesReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 1000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            // Builds a comment and its expected text together: the text is the inside with each
            // quoted-pair replaced by its second character and nested parentheses kept.
            // Some comments start nested near the limit of 32, so both sides of it come up.
            let start = generator.bernoulli(0.3) ? generator.integer(in: 28 ... 34) : 1
            var spelled = String(repeating: "(", count: start)
            var text = String(repeating: "(", count: start - 1)
            var depth = start
            var deepest = start
            for _ in 0 ..< generator.integer(in: 0 ... 40) {
                switch generator.integer(in: 0 ..< 4) {
                case 0:
                    let piece = Self.ctext[generator.integer(in: 0 ..< Self.ctext.count)]
                    spelled += piece
                    text += piece
                case 1:
                    let pair = Self.quotedPairs[generator.integer(in: 0 ..< Self.quotedPairs.count)]
                    spelled += pair
                    text += String(pair.dropFirst())
                case 2:
                    spelled += "("
                    text += "("
                    depth += 1
                    deepest = max(deepest, depth)
                default:
                    guard depth > 1 else { continue }
                    spelled += ")"
                    text += ")"
                    depth -= 1
                }
            }
            spelled += String(repeating: ")", count: depth)
            text += String(repeating: ")", count: depth - 1)
            let expected: [ProductOrComment]? = deepest <= 32 ? [.comment(text)] : nil

            let actual = (try? UserAgent("a " + spelled))?.rest

            #expect(actual == expected, "\(spelled)")
        }
    }
}
