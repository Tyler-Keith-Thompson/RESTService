internal import Parsing

extension AcceptEncoding {
    /// One element of an `Accept-Encoding` field (RFC 9110 §12.5.3): a content coding,
    /// `identity` or `*`, and its weight, `codings [ weight ]`.
    ///
    /// Equality compares the coding case-insensitively, as RFC 9110 §8.4.1 makes every content
    /// coding, and the weight exactly.
    public struct Preference: Hashable, Sendable {
        /// The content coding, such as `gzip`, as it was written; `identity` for no encoding, or
        /// `*` for any content coding the field doesn't list (RFC 9110 §12.5.3).
        public let coding: String
        /// How much the coding is preferred: 1000 thousandths when the element has no `q`
        /// (RFC 9110 §12.4.2), and 0 when the coding is not acceptable.
        public let quality: QualityValue

        /// A preference for `coding` weighted `quality`.
        ///
        /// - Parameters:
        ///   - coding: The content coding, a token (RFC 9110 §8.4.1), `identity` or `*`.
        ///   - quality: The weight. A weight of 1000 thousandths is sent with no `q`, which
        ///     RFC 9110 §12.4.2 reads as 1.
        /// - Throws: ``MalformedContentNegotiation`` when `coding` is not a token.
        /// - Complexity: O(*n*), where *n* is the length of `coding` in UTF-8.
        public init(coding: String, quality: QualityValue) throws(MalformedContentNegotiation) {
            // codings = content-coding / "identity" / "*" (RFC 9110 §12.5.3), content-coding =
            // token (§8.4.1). `identity` is a token and `*` a tchar, so the token check admits
            // all three.
            guard coding.utf8.isToken else { throw MalformedContentNegotiation() }
            self.init(uncheckedCoding: coding, quality: quality)
        }

        /// A preference whose coding the caller has already checked.
        init(uncheckedCoding coding: String, quality: QualityValue) {
            self.coding = coding
            self.quality = quality
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.coding.asciiLowercased == rhs.coding.asciiLowercased && lhs.quality == rhs.quality
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(coding.asciiLowercased)
            hasher.combine(quality)
        }

        /// The element as it is sent: the coding, then `;q=` and the weight unless it is 1.
        var fieldValue: String {
            coding + quality.weightSuffix
        }
    }
}

extension AcceptEncoding.Preference {
    /// Reads `codings [ weight ]` (RFC 9110 §12.5.3).
    static func parser() -> some Parser<Substring.UTF8View, AcceptEncoding.Preference> {
        // codings = content-coding / "identity" / "*" (RFC 9110 §12.5.3), content-coding =
        // token (§8.4.1): `identity` is a token and `*` a tchar, so Token reads all three.
        Parse { (coding: String, quality: QualityValue) in
            AcceptEncoding.Preference(uncheckedCoding: coding, quality: quality)
        } with: {
            Token()
            OptionalWeight()
        }
    }
}
