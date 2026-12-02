internal import Parsing

extension AcceptCharset {
    /// One element of an `Accept-Charset` field (RFC 9110 §12.5.2): a charset, or `*`, and its
    /// weight, `( token / "*" ) [ weight ]`.
    ///
    /// Equality compares the charset case-insensitively, as RFC 9110 §8.3.2 matches charset
    /// names, and the weight exactly.
    public struct Preference: Hashable, Sendable {
        /// The charset's name, such as `utf-8`, as it was written, or `*` for every charset the
        /// field doesn't name elsewhere (RFC 9110 §12.5.2).
        public let charset: String
        /// How much the charset is preferred: 1000 thousandths when the element has no `q`
        /// (RFC 9110 §12.4.2), and 0 when the charset is not acceptable.
        public let quality: QualityValue

        /// A preference for `charset` weighted `quality`.
        ///
        /// - Parameters:
        ///   - charset: The charset's name, a token (RFC 9110 §5.6.2), or `*`.
        ///   - quality: The weight. A weight of 1000 thousandths is sent with no `q`, which
        ///     RFC 9110 §12.4.2 reads as 1.
        /// - Throws: ``MalformedContentNegotiation`` when `charset` is not a token.
        /// - Complexity: O(*n*), where *n* is the length of `charset` in UTF-8.
        public init(charset: String, quality: QualityValue) throws(MalformedContentNegotiation) {
            // `*` is a tchar, so the token check admits the wildcard of `( token / "*" )` too.
            guard charset.utf8.isToken else { throw MalformedContentNegotiation() }
            self.init(uncheckedCharset: charset, quality: quality)
        }

        /// A preference whose charset the caller has already checked.
        init(uncheckedCharset charset: String, quality: QualityValue) {
            self.charset = charset
            self.quality = quality
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.charset.asciiLowercased == rhs.charset.asciiLowercased && lhs.quality == rhs.quality
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(charset.asciiLowercased)
            hasher.combine(quality)
        }

        /// The element as it is sent: the charset, then `;q=` and the weight unless it is 1.
        var fieldValue: String {
            charset + quality.weightSuffix
        }
    }
}

extension AcceptCharset.Preference {
    /// Reads `( token / "*" ) [ weight ]` (RFC 9110 §12.5.2).
    static func parser() -> some Parser<Substring.UTF8View, AcceptCharset.Preference> {
        // `*` is a tchar, so Token reads both alternatives of `( token / "*" )`.
        Parse { (charset: String, quality: QualityValue) in
            AcceptCharset.Preference(uncheckedCharset: charset, quality: quality)
        } with: {
            Token()
            OptionalWeight()
        }
    }
}
