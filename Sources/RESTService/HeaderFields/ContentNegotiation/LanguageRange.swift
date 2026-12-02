internal import Parsing

/// A basic language range (RFC 4647 §2.1): a language tag's subtags, such as `en-GB`, or `*` for
/// any language, as an `Accept-Language` field lists them.
///
/// RFC 4647 §2.1 defines it:
///
/// > `language-range = (1*8ALPHA *("-" 1*8alphanum)) / "*"`
/// >
/// > `alphanum = ALPHA / DIGIT`
///
/// and §2 compares it case-insensitively:
///
/// > Language tags and thus language ranges are to be treated as case-insensitive: there exist
/// > conventions for the capitalization of some of the subtags, but these MUST NOT be taken to
/// > carry meaning.
///
/// So equality ignores ASCII case, and `en-GB` equals `EN-gb`. A range needn't name a registered
/// language: §2.1 has no requirement that it be well-formed under RFC 5646 or registered.
public struct LanguageRange: Hashable, Sendable {
    /// The subtags, in order, as they were written: `["en", "GB"]` for `en-GB`, and `["*"]` for
    /// the wildcard.
    public let subtags: [String]

    /// The language range of `subtags`, joined with hyphens.
    ///
    /// - Parameter subtags: `["*"]` for any language, or one to eight letters, then any number of
    ///   subtags of one to eight letters and digits.
    /// - Throws: ``MalformedContentNegotiation`` when `subtags` is empty, its first subtag is not
    ///   one to eight letters, or a later one is not one to eight letters and digits.
    /// - Complexity: O(*n*), where *n* is the length of the subtags in UTF-8.
    public init(subtags: [String]) throws(MalformedContentNegotiation) {
        guard subtags == ["*"] || subtags.isBasicLanguageRange else { throw MalformedContentNegotiation() }
        self.init(uncheckedSubtags: subtags)
    }

    /// A language range whose subtags the caller has already checked.
    init(uncheckedSubtags subtags: [String]) {
        self.subtags = subtags
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.subtags.map(\.asciiLowercased) == rhs.subtags.map(\.asciiLowercased)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(subtags.map(\.asciiLowercased))
    }

    /// The language range as it is sent: the subtags joined with hyphens.
    var fieldValue: String {
        subtags.joined(separator: "-")
    }
}

extension LanguageRange {
    /// Reads a basic language range, `(1*8ALPHA *("-" 1*8alphanum)) / "*"` (RFC 4647 §2.1).
    static func parser() -> some Parser<Substring.UTF8View, LanguageRange> {
        BasicLanguageRange()
    }
}

/// Reads a basic language range, `(1*8ALPHA *("-" 1*8alphanum)) / "*"` (RFC 4647 §2.1).
private struct BasicLanguageRange: Parser {
    // The alternatives start with different bytes, `*` and a letter, and each subtag after the
    // first starts with `-`, so this looks at the next byte to choose, rather than a `OneOf`
    // trying `*` first and a `Many` ending on a `-` that isn't there: each of those throws and
    // catches a parsing error for every range, which on Linux costs microseconds a byte test
    // doesn't. A ninth letter or digit in a subtag is left unread, so the caller's grammar fails
    // on it.
    func parse(_ input: inout Substring.UTF8View) throws -> LanguageRange {
        if input.first == UInt8(ascii: "*") {
            try "*".utf8.parse(&input)
            return LanguageRange(uncheckedSubtags: ["*"])
        }
        var subtags = [try Prefix<Substring.UTF8View>(1 ... 8) { (byte: UInt8) in byte.isLetter }.parse(&input)]
        while input.first == UInt8(ascii: "-") {
            try "-".utf8.parse(&input)
            subtags.append(try Prefix<Substring.UTF8View>(1 ... 8) { (byte: UInt8) in byte.isLetterOrDigit }.parse(&input))
        }
        return LanguageRange(uncheckedSubtags: subtags.map { String(decoding: $0, as: UTF8.self) })
    }
}

extension [String] {
    /// Whether the subtags are `1*8ALPHA *("-" 1*8alphanum)` (RFC 4647 §2.1): a first subtag of
    /// one to eight letters, then any number of one to eight letters and digits.
    fileprivate var isBasicLanguageRange: Bool {
        guard let first else { return false }
        return (1 ... 8).contains(first.utf8.count) && first.utf8.allSatisfy(\.isLetter)
            && dropFirst().allSatisfy { (1 ... 8).contains($0.utf8.count) && $0.utf8.allSatisfy(\.isLetterOrDigit) }
    }
}

extension UInt8 {
    /// Whether the byte is ALPHA, an ASCII letter (RFC 5234 Appendix B.1).
    fileprivate var isLetter: Bool { (0x41 ... 0x5A).contains(self) || (0x61 ... 0x7A).contains(self) }

    /// Whether the byte is alphanum, an ASCII letter or digit (RFC 4647 §2.1).
    fileprivate var isLetterOrDigit: Bool { isLetter || (0x30 ... 0x39).contains(self) }
}
