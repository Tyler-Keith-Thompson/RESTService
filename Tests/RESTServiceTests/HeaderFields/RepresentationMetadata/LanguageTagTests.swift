import RESTService
import Testing

@Suite("LanguageTag")
struct LanguageTagTests {
    // MARK: Well-formed

    @Test("RFC 9110 §8.5.1's example tags are well-formed", arguments: [
        "fr", "en-US", "es-419", "az-Arab", "x-pig-latin", "man-Nkoo-GN",
    ])
    func rfc9110Examples(tag: String) throws {
        let expected: [String] = tag.split(separator: "-").map(String.init)

        let actual = try LanguageTag(subtags: expected)

        #expect(actual.subtags == expected)
    }

    @Test("RFC 5646 Appendix A's example tags parse as a Content-Language to their subtags", arguments: [
        "de", "ja", "i-enochian", "zh-Hant", "sr-Latn", "zh-cmn-Hans-CN", "cmn-Hans-CN", "zh-yue-HK", "yue-HK", "zh-Hans-CN",
        "sr-Latn-RS", "sl-rozaj", "sl-rozaj-biske", "sl-nedis", "de-CH-1901", "sl-IT-nedis", "hy-Latn-IT-arevela", "de-DE",
        "de-CH-x-phonebk", "az-Arab-x-AZE-derbend", "x-whatever", "qaa-Qaaa-QM-x-southern", "de-Qaaa", "sr-Latn-QM",
        "sr-Qaaa-RS", "en-US-u-islamcal", "zh-CN-a-myext-x-private", "en-a-myext-b-another",
    ])
    func rfc5646Examples(tag: String) throws {
        let subtags: [String] = tag.split(separator: "-").map(String.init)

        let actual = try ContentLanguage(tag)

        #expect(actual.tags.map(\.subtags) == [subtags])
    }

    @Test("A primary language of two to eight letters is well-formed, at each length RFC 5646 §2.1 names", arguments: [
        "en", "haw", "abcd", "abcde", "abcdefgh",
    ])
    func languageLengths(language: String) throws {
        let expected: [String] = [language]

        let actual = try LanguageTag(subtags: expected)

        #expect(actual.subtags == expected)
    }

    @Test("Up to three extended language subtags follow a language of two or three letters (RFC 5646 §2.1)", arguments: [
        ["zh", "yue"], ["zh", "min", "nan"], ["abc", "def", "ghi", "jkl"], ["zh", "yue", "Hant", "HK"],
    ])
    func extendedLanguages(subtags: [String]) throws {
        let actual = try LanguageTag(subtags: subtags)

        #expect(actual.subtags == subtags)
    }

    @Test("A region is two letters or three digits, and a variant five to eight letters and digits or a digit and three more (RFC 5646 §2.1)", arguments: [
        ["en", "GB"], ["es", "419"], ["de", "1996"], ["de", "1a2b"], ["en", "abcde"], ["en", "12345678"], ["de", "DE", "1901", "abcde"],
    ])
    func regionsAndVariants(subtags: [String]) throws {
        let actual = try LanguageTag(subtags: subtags)

        #expect(actual.subtags == subtags)
    }

    @Test("Every grandfathered tag RFC 5646 §2.1 lists is well-formed, in any case", arguments: [
        "en-GB-oed", "i-ami", "i-bnn", "i-default", "i-enochian", "i-hak", "i-klingon", "i-lux", "i-mingo", "i-navajo", "i-pwn",
        "i-tao", "i-tay", "i-tsu", "sgn-BE-FR", "sgn-BE-NL", "sgn-CH-DE", "art-lojban", "cel-gaulish", "no-bok", "no-nyn",
        "zh-guoyu", "zh-hakka", "zh-min", "zh-min-nan", "zh-xiang", "I-KLINGON", "EN-gb-OED",
    ])
    func grandfathered(tag: String) throws {
        let subtags: [String] = tag.split(separator: "-").map(String.init)

        let actual = try LanguageTag(subtags: subtags)

        #expect(actual.subtags == subtags)
    }

    @Test("A private use tag is x and one or more subtags of one to eight characters, in either case (RFC 5646 §2.1)", arguments: [
        ["x", "a"], ["X", "abcdefgh"], ["x", "1", "22", "a1b2c3d4"], ["en", "x", "US"], ["en", "X", "a"],
    ])
    func privateUse(subtags: [String]) throws {
        let actual = try LanguageTag(subtags: subtags)

        #expect(actual.subtags == subtags)
    }

    // RFC 5646 §2.2.9: "A tag is considered "well-formed" if it conforms to the ABNF (Section
    // 2.1)", while "There are no duplicate singleton (extension) subtags" is a condition of a
    // "valid" one. Appendix A lists this tag among its invalid ones.
    @Test("A tag repeating a singleton is well-formed though invalid (RFC 5646 §2.2.9), so it reads")
    func repeatedSingletonIsWellFormed() throws {
        let expected: [String] = ["ar", "a", "aaa", "b", "bbb", "a", "ccc"]

        let actual = try LanguageTag(subtags: expected)

        #expect(actual.subtags == expected)
    }

    // MARK: Equality

    @Test("Tags compare case-insensitively, RFC 5646 §2.1.1's mn-Cyrl-MN equal to MN-cYRL-mn and mN-cYrL-Mn")
    func caseInsensitive() throws {
        let sut = try LanguageTag(subtags: ["mn", "Cyrl", "MN"])
        let upper = try LanguageTag(subtags: ["MN", "cYRL", "mn"])
        let mixed = try LanguageTag(subtags: ["mN", "cYrL", "Mn"])
        let other = try LanguageTag(subtags: ["mn", "Cyrl"])

        #expect(sut == upper)
        #expect(sut == mixed)
        #expect(sut.hashValue == upper.hashValue)
        #expect(sut.hashValue == mixed.hashValue)
        #expect(sut != other)
    }

    // MARK: Errors

    @Test("Subtags that break RFC 5646 §2.1's grammar throw MalformedRepresentationMetadata", arguments: [
        // No subtags, an empty subtag, and characters other than letters and digits.
        [], [""], ["en", ""], ["en-US"], ["e n"], ["\u{E9}n"], ["en_GB"],
        // A primary language of one or nine letters, or not all letters.
        ["e"], ["abcdefghi"], ["e1"], ["1en"],
        // A subtag of nine characters anywhere.
        ["en", "abcdefghi"], ["x", "abcdefghi"],
        // A fourth extended language, or one after a language of four letters or more.
        ["abc", "def", "ghi", "jkl", "mno"], ["abcd", "efg"],
        // Two regions, a script after a region, and a variant of four letters.
        ["de", "419", "DE"], ["en", "US", "Latn"], ["en", "US", "abcd"],
        // An extension first, a singleton with no subtag or a one-character one after it.
        ["a", "DE"], ["en", "a"], ["tlh", "a", "b", "foo"], ["en", "a", "b"],
        // A private use part with nothing after it, and a lone x.
        ["en", "x"], ["x"],
        // An i- tag RFC 5646 §2.1 doesn't list.
        ["i", "foo"],
    ])
    func malformed(subtags: [String]) {
        #expect(throws: MalformedRepresentationMetadata()) { try LanguageTag(subtags: subtags) }
    }
}
