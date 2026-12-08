// Property tests of the quoted-string rule (RFC 9110 §5.6.4), read through the fields that carry
// one, against a naive reference: a regular expression transliterated from the ABNF, which
// accepts exactly the text the parser reads, and the text with each backslash dropped from before
// the character it escapes.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Generators
import PropertyBased
import RESTService
import Sampling
import Testing

@Suite("Quoted-string: properties")
struct QuotedStringPropertyTests {
    // quoted-string = DQUOTE *( qdtext / quoted-pair ) DQUOTE, with
    // qdtext = HTAB / SP / %x21 / %x23-5B / %x5D-7E / obs-text and
    // quoted-pair = "\" ( HTAB / SP / VCHAR / obs-text ), then the OWS a field may end with.
    static let quotedString = #""(?:[\t !#-\[\]-~\u{80}-\u{10FFFF}]|\\[\t -~\u{80}-\u{10FFFF}])*"[ \t]*"#

    /// Pieces of quoted-strings and of text that breaks them: qdtext, quoted-pairs, quotes and
    /// backslashes alone, obs-text, and control characters escaped and not. No `;` or `,`, which
    /// after a quote that ends the quoted-string early would start another parameter or list
    /// element, where the reference reads only one.
    static let pieces = ["a", "Z", " ", "\t", "=", "é", "日", "\"", "\\", "\\\"", "\\\\", "\\a", "\\ ", "\\é", "\u{01}", "\\\u{01}", "\u{7F}", "\\\u{7F}"]

    @Test("A Content-Type parameter value strung from pieces reads exactly when RFC 9110's quoted-string matches it, as its text with each quoted-pair unescaped", .tags(.randomized))
    func mediaTypeParameterMatchesGrammar() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let pattern = try Regex(Self.quotedString)

        await propertyCheck(count: 4000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let content = (0 ..< generator.integer(in: 0 ... 8)).map { _ in Self.pieces[generator.integer(in: 0 ..< Self.pieces.count)] }.joined()
            let value = "\"" + content + (generator.bernoulli(0.8) ? "\"" : "")
            // The text between the quotes, each backslash dropped and the character after it kept.
            func unescaped(_ quoted: String) -> String {
                var text = ""
                var isEscaped = false
                for character in quoted.dropFirst().dropLast() {
                    if !isEscaped && character == "\\" {
                        isEscaped = true
                    } else {
                        text.append(character)
                        isEscaped = false
                    }
                }
                return text
            }
            let matches = (try? pattern.wholeMatch(in: value)) != nil
            let trimmed = String(value.reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed())
            let expected: String? = matches ? unescaped(trimmed) : nil

            let actual = (try? MediaType("text/plain;a=" + value))?.parameters.first?.value

            #expect(actual == expected, "\(value)")
        }
    }

    @Test("A Cache-Control argument strung from pieces reads exactly when RFC 9110's quoted-string matches it, as its text with each quoted-pair unescaped", .tags(.randomized))
    func cacheControlArgumentMatchesGrammar() async throws {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let pattern = try Regex(Self.quotedString)

        await propertyCheck(count: 4000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let content = (0 ..< generator.integer(in: 0 ... 8)).map { _ in Self.pieces[generator.integer(in: 0 ..< Self.pieces.count)] }.joined()
            let value = "\"" + content + (generator.bernoulli(0.8) ? "\"" : "")
            // The text between the quotes, each backslash dropped and the character after it kept.
            func unescaped(_ quoted: String) -> String {
                var text = ""
                var isEscaped = false
                for character in quoted.dropFirst().dropLast() {
                    if !isEscaped && character == "\\" {
                        isEscaped = true
                    } else {
                        text.append(character)
                        isEscaped = false
                    }
                }
                return text
            }
            // The argument of the one directive, an extension, that the value reads as.
            func argument(of cacheControl: CacheControl) -> String? {
                guard cacheControl.directives.count == 1, case .extension(let directive) = cacheControl.directives[0] else { return nil }
                return directive.argument
            }
            let matches = (try? pattern.wholeMatch(in: value)) != nil
            let trimmed = String(value.reversed().drop(while: { $0 == " " || $0 == "\t" }).reversed())
            let expected: String? = matches ? unescaped(trimmed) : nil

            let actual = (try? CacheControl("x-a=" + value)).flatMap(argument)

            #expect(actual == expected, "\(value)")
        }
    }
}
