internal import Parsing

/// A well-formed language tag (RFC 5646 §2.1): a natural language's subtags, such as `en-US`,
/// as a `Content-Language` field lists them.
///
/// RFC 9110 §8.5.1 takes the rule from RFC 5646:
///
/// > `language-tag = <Language-Tag, see [RFC5646], Section 2.1>`
///
/// which RFC 5646 §2.1 defines:
///
/// > `Language-Tag = langtag / privateuse / grandfathered`
/// >
/// > `langtag = language ["-" script] ["-" region] *("-" variant) *("-" extension)
/// > ["-" privateuse]`
///
/// with a primary language of two to eight letters, up to three extended language subtags of
/// three letters after a language of two or three, a script of four letters, a region of two
/// letters or three digits, variants of five to eight letters and digits or a digit and three
/// more, extensions of a singleton and subtags of two to eight, and a private use part of `x` and
/// subtags of one to eight. A tag may be private use alone (`x-pig-latin`), or one of the
/// grandfathered tags §2.1 lists (`i-klingon`, `en-GB-oed`).
///
/// RFC 5646 §2.2.9 calls a tag that follows this grammar well-formed, and that is what a
/// `LanguageTag` checks. It doesn't look subtags up in the IANA Language Subtag Registry, so a
/// well-formed tag naming no language, such as `qq-ZZ`, is a `LanguageTag`. Repeated variants
/// and singletons make a tag invalid (§2.2.9) but not malformed, so they are kept.
///
/// §2.1.1 compares tags case-insensitively:
///
/// > At all times, language tags and their subtags, including private use and extensions, are to
/// > be treated as case insensitive
///
/// So equality ignores ASCII case, and `mn-Cyrl-MN` equals `MN-cYRL-mn`. The subtags keep the case
/// they were written in, which is the one sent.
public struct LanguageTag: Hashable, Sendable {
    /// The subtags, in order, as they were written: `["en", "US"]` for `en-US`.
    public let subtags: [String]

    /// The language tag of `subtags`, joined with hyphens.
    ///
    /// - Parameter subtags: The subtags of a well-formed language tag (RFC 5646 §2.1), each one
    ///   to eight ASCII letters and digits, such as `["zh", "Hant", "TW"]`.
    /// - Throws: ``MalformedRepresentationMetadata`` when the subtags don't form a well-formed
    ///   language tag: when `subtags` is empty, a subtag is empty, longer than eight characters
    ///   or holds a character other than a letter or digit, or the subtags break §2.1's grammar,
    ///   such as a primary language of one letter (`["e"]`) or a singleton with no subtag after it
    ///   (`["en", "a"]`).
    /// - Complexity: O(*n*), where *n* is the length of the subtags in UTF-8.
    public init(subtags: [String]) throws(MalformedRepresentationMetadata) {
        guard subtags.allSatisfy(\.utf8.isSubtag), subtags.isWellFormedLanguageTag else { throw MalformedRepresentationMetadata() }
        self.init(uncheckedSubtags: subtags)
    }

    /// A language tag whose subtags the caller has already checked.
    init(uncheckedSubtags subtags: [String]) {
        self.subtags = subtags
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.subtags.map(\.asciiLowercased) == rhs.subtags.map(\.asciiLowercased)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(subtags.map(\.asciiLowercased))
    }

    /// The language tag as it is sent: the subtags joined with hyphens.
    var fieldValue: String {
        subtags.joined(separator: "-")
    }
}

extension LanguageTag {
    /// Reads a well-formed language tag, `Language-Tag` (RFC 5646 §2.1).
    static func parser() -> some Parser<Substring.UTF8View, LanguageTag> {
        WellFormedLanguageTag()
    }
}

/// Reads a well-formed language tag, `Language-Tag` (RFC 5646 §2.1).
///
/// Every subtag type of §2.1 is told apart by its length, its characters and its position, as
/// §2.1 says ("each subtag's type can be recognized solely by these features"), so this reads the
/// subtags first, `1*8alphanum *("-" 1*8alphanum)`, the RFC 3066 form §2.2.9 says every
/// well-formed tag also has, and then checks the run against §2.1's productions.
private struct WellFormedLanguageTag: Parser {
    // Each subtag after the first starts with `-`, so this looks at the next byte to go on,
    // rather than a `Many` ending on a `-` that isn't there: that throws and catches a parsing
    // error for every tag, which on Linux costs microseconds a byte test doesn't. A ninth letter
    // or digit in a subtag is left unread, so the caller's grammar fails on it.
    func parse(_ input: inout Substring.UTF8View) throws -> LanguageTag {
        var subtags = [try Subtag().parse(&input)]
        while input.first == UInt8(ascii: "-") {
            try "-".utf8.parse(&input)
            subtags.append(try Subtag().parse(&input))
        }
        guard subtags.isWellFormedLanguageTag else { throw MalformedRepresentationMetadata() }
        return LanguageTag(uncheckedSubtags: subtags)
    }
}

/// Reads one subtag, `1*8alphanum` (RFC 5646 §2.1), as text.
private struct Subtag: Parser {
    var body: some Parser<Substring.UTF8View, String> {
        // alphanum = (ALPHA / DIGIT) (RFC 5646 §2.1); "All subtags have a maximum length of eight
        // characters." Every alphanum is ASCII, so the bytes are UTF-8.
        Prefix(1 ... 8) { (byte: UInt8) in byte.isLetter || byte.isDigit }
            .map { String(decoding: $0, as: UTF8.self) }
    }
}

extension [String] {
    /// Whether the subtags, each already one to eight letters and digits, form a
    /// `Language-Tag = langtag / privateuse / grandfathered` (RFC 5646 §2.1).
    ///
    /// Each subtag type is told apart by its length, characters and position (§2.1), so one
    /// pass from the left decides it: a subtag that fits the next optional part is that part,
    /// and nothing later could have read it instead.
    fileprivate var isWellFormedLanguageTag: Bool {
        guard let first else { return false }
        // privateuse = "x" 1*("-" (1*8alphanum)). ABNF strings are case-insensitive
        // (RFC 5234 §2.3).
        if first.utf8.isPrivateUseSingleton { return count > 1 }
        return isLangtag || isIrregularGrandfathered
    }

    /// Whether the subtags are a `langtag` (RFC 5646 §2.1).
    private var isLangtag: Bool {
        var rest = self[...]
        // language = 2*3ALPHA ["-" extlang] / 4ALPHA / 5*8ALPHA
        guard let language = rest.popFirst(), (2 ... 8).contains(language.utf8.count), language.utf8.allSatisfy(\.isLetter) else { return false }
        // extlang = 3ALPHA *2("-" 3ALPHA), only after a language of two or three letters.
        if language.utf8.count <= 3 {
            var extendedLanguages = 0
            while extendedLanguages < 3, let next = rest.first, next.utf8.count == 3, next.utf8.allSatisfy(\.isLetter) {
                rest.removeFirst()
                extendedLanguages += 1
            }
        }
        // script = 4ALPHA
        if let next = rest.first, next.utf8.count == 4, next.utf8.allSatisfy(\.isLetter) { rest.removeFirst() }
        // region = 2ALPHA / 3DIGIT
        if let next = rest.first, (next.utf8.count == 2 && next.utf8.allSatisfy(\.isLetter)) || (next.utf8.count == 3 && next.utf8.allSatisfy(\.isDigit)) {
            rest.removeFirst()
        }
        // variant = 5*8alphanum / (DIGIT 3alphanum)
        while let next = rest.first, next.utf8.count >= 5 || (next.utf8.count == 4 && next.utf8.first?.isDigit == true) {
            rest.removeFirst()
        }
        // extension = singleton 1*("-" (2*8alphanum)); singleton is any alphanum but `x`.
        while let next = rest.first, next.utf8.count == 1, !next.utf8.isPrivateUseSingleton {
            rest.removeFirst()
            guard let subtag = rest.first, subtag.utf8.count >= 2 else { return false }
            while let subtag = rest.first, subtag.utf8.count >= 2 { rest.removeFirst() }
        }
        // ["-" privateuse], privateuse = "x" 1*("-" (1*8alphanum))
        if let next = rest.first, next.utf8.isPrivateUseSingleton { return rest.count > 1 }
        return rest.isEmpty
    }

    /// Whether the subtags are one of the irregular grandfathered tags (RFC 5646 §2.1), in any
    /// case. The regular ones are also langtags, so ``isLangtag`` reads them.
    private var isIrregularGrandfathered: Bool {
        LanguageTag.irregularTags.contains(joined(separator: "-").asciiLowercased)
    }
}

extension LanguageTag {
    /// RFC 5646 §2.1's `irregular` tags, lowercased: "irregular tags do not match the 'langtag'
    /// production and would not otherwise be considered 'well-formed'".
    fileprivate static let irregularTags: Set<String> = [
        "en-gb-oed", "i-ami", "i-bnn", "i-default", "i-enochian", "i-hak", "i-klingon", "i-lux", "i-mingo",
        "i-navajo", "i-pwn", "i-tao", "i-tay", "i-tsu", "sgn-be-fr", "sgn-be-nl", "sgn-ch-de",
    ]
}

extension String.UTF8View {
    /// Whether the text is one subtag, one to eight ASCII letters and digits (RFC 5646 §2.1).
    fileprivate var isSubtag: Bool {
        (1 ... 8).contains(count) && allSatisfy { $0.isLetter || $0.isDigit }
    }

    /// Whether the text is `x` in either case, which starts a private use part (RFC 5646 §2.1).
    fileprivate var isPrivateUseSingleton: Bool {
        count == 1 && (first == UInt8(ascii: "x") || first == UInt8(ascii: "X"))
    }
}

extension UInt8 {
    /// Whether the byte is ALPHA, an ASCII letter (RFC 5234 Appendix B.1).
    fileprivate var isLetter: Bool { (0x41 ... 0x5A).contains(self) || (0x61 ... 0x7A).contains(self) }

    /// Whether the byte is DIGIT, an ASCII digit (RFC 5234 Appendix B.1).
    fileprivate var isDigit: Bool { (0x30 ... 0x39).contains(self) }
}
