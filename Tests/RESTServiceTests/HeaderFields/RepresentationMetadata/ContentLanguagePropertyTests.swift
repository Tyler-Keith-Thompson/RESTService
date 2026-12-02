// Property tests of LanguageTag and ContentLanguage: subtags near RFC 5646 §2.1's grammar make a
// LanguageTag exactly when a regular expression transliterated from §2.1's ABNF matches them, and
// any list of well-formed tags serializes and parses back to itself, also through any spelling
// RFC 9110 allows (optional whitespace, empty elements, any case).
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

@Suite("ContentLanguage: properties")
struct ContentLanguagePropertyTests {
    /// Letters, digits and `x`, few so subtags of each type turn up often.
    static let letters: [Character] = Array("abXZ")
    static let digits: [Character] = Array("09")
    /// Grandfathered tags, irregular and regular, and lookalikes that aren't.
    static let grandfathered: [String] = ["i-klingon", "I-AMI", "en-GB-oed", "sgn-CH-DE", "zh-min-nan", "art-lojban", "i-foo", "sgn-CH-FR"]

    /// RFC 5646 §2.1's `Language-Tag`, transliterated, in any case (§2.1.1).
    static let languageTagPattern: String = {
        let alphanum = "[a-z0-9]"
        let language = "(?:[a-z]{2,3}(?:-[a-z]{3}){0,3}|[a-z]{4}|[a-z]{5,8})"
        let script = "(?:-[a-z]{4})?"
        let region = "(?:-(?:[a-z]{2}|[0-9]{3}))?"
        let variant = "(?:-(?:\(alphanum){5,8}|[0-9]\(alphanum){3}))*"
        let singleton = "[0-9a-wyz]"
        let extensions = "(?:-\(singleton)(?:-\(alphanum){2,8})+)*"
        let privateUse = "x(?:-\(alphanum){1,8})+"
        let langtag = "\(language)\(script)\(region)\(variant)\(extensions)(?:-\(privateUse))?"
        let irregular = "en-gb-oed|i-ami|i-bnn|i-default|i-enochian|i-hak|i-klingon|i-lux|i-mingo|i-navajo|i-pwn|i-tao|i-tay|i-tsu|sgn-be-fr|sgn-be-nl|sgn-ch-de"
        let regular = "art-lojban|cel-gaulish|no-bok|no-nyn|zh-guoyu|zh-hakka|zh-min|zh-min-nan|zh-xiang"
        return "(?i)(?:\(langtag)|\(privateUse)|\(irregular)|\(regular))"
    }()

    @Test("Subtags make a LanguageTag exactly when a transliteration of RFC 5646 §2.1's ABNF matches them", .tags(.randomized))
    func wellFormednessMatchesReference() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })

        await propertyCheck(count: 2000, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let reference = try Regex(Self.languageTagPattern)
            let subtags: [String]
            if generator.bernoulli(0.1) {
                subtags = Self.grandfathered[generator.integer(in: 0 ..< Self.grandfathered.count)].split(separator: "-").map(String.init)
            } else {
                // One to six subtags of one to eight characters, each all letters, all digits, or
                // a digit then letters, the shapes §2.1 tells subtag types apart by.
                subtags = (0 ..< generator.integer(in: 1 ... 6)).map { _ in
                    let length = generator.integer(in: 1 ... 8)
                    let shape = generator.integer(in: 0 ... 3)
                    return String((0 ..< length).map { index in
                        let isDigit = shape == 1 || (shape == 2 && index == 0) || (shape == 3 && generator.bernoulli(0.3))
                        return isDigit ? Self.digits[generator.integer(in: 0 ..< Self.digits.count)] : Self.letters[generator.integer(in: 0 ..< Self.letters.count)]
                    })
                }
            }
            let expected = (try? reference.wholeMatch(in: subtags.joined(separator: "-"))) != nil

            let actual = (try? LanguageTag(subtags: subtags)) != nil

            #expect(actual == expected, "\(subtags)")
        }
    }

    @Test("Any list of well-formed tags serializes and parses back to itself, and parses to the same tags through any spelling RFC 9110 allows", .tags(.randomized))
    func roundTrip() async {
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        // Well-formed tags of every kind, each a choice of subtags so case varies per draw.
        let tags: [[String]] = [
            ["en"], ["zh", "Hant", "TW"], ["es", "419"], ["x", "pig", "latin"], ["i", "klingon"], ["en", "GB", "oed"], ["zh", "cmn", "Hans", "CN"],
            ["de", "CH", "1901"], ["en", "US", "u", "islamcal"], ["zh", "CN", "a", "myext", "x", "private"], ["abcdefgh"], ["sl", "rozaj", "biske"],
        ]

        await propertyCheck(count: 500, input: seeds) { seed in
            var generator = Xoshiro256StarStar(seed: seed)
            let chosen: [[String]] = (0 ..< generator.integer(in: 0 ... 5)).map { _ in
                tags[generator.integer(in: 0 ..< tags.count)].map { subtag in
                    String(subtag.map { character in generator.bernoulli(0.5) ? Character(character.uppercased()) : Character(character.lowercased()) })
                }
            }
            let expected = try ContentLanguage(chosen.map { try LanguageTag(subtags: $0) })
            let separators = [",", ", ", " ,", "\t,\t", ", ,", ",,", " , \t,"]
            let ends = ["", " ", "\t", ",", " , "]
            let spelled = ends[generator.integer(in: 0 ..< ends.count)]
                + chosen.enumerated().map { index, subtags in (index == 0 ? "" : separators[generator.integer(in: 0 ..< separators.count)]) + subtags.joined(separator: "-") }.joined()
                + ends[generator.integer(in: 0 ..< ends.count)]

            let actual = try ContentLanguage(expected.fieldValue)
            let actualSpelled = try ContentLanguage(spelled)

            #expect(actual == expected)
            #expect(actual.tags.map(\.subtags) == chosen)
            #expect(actual.fieldValue == expected.fieldValue)
            #expect(actualSpelled.tags.map(\.subtags) == chosen, "\(spelled)")
        }
    }
}
