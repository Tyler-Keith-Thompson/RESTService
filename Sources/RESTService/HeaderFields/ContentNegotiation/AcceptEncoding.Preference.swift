internal import Parsing

extension AcceptEncoding {
    /// One element of an `Accept-Encoding` field (RFC 9110 §12.5.3): a content coding,
    /// `identity` or `*`, and its weight, `codings [ weight ]`.
    ///
    /// Equality compares the codings as ``Coding`` does, ignoring ASCII case and reading `x-gzip`
    /// as `gzip` and `x-compress` as `compress` (RFC 9110 §8.4.1), and the weights exactly.
    public struct Preference: Hashable, Sendable {
        /// The content coding, `identity` for no encoding, or `*` for any content coding the
        /// field doesn't list (RFC 9110 §12.5.3).
        public let coding: Coding
        /// How much the coding is preferred: 1000 thousandths when the element has no `q`
        /// (RFC 9110 §12.4.2), and 0 when the coding is not acceptable.
        public let quality: QualityValue

        /// A preference for `coding` weighted `quality`.
        ///
        /// - Parameters:
        ///   - coding: The content coding, ``Coding/identity`` or ``Coding/any``.
        ///   - quality: The weight. A weight of 1000 thousandths is sent with no `q`, which
        ///     RFC 9110 §12.4.2 reads as 1.
        public init(coding: Coding, quality: QualityValue) {
            self.coding = coding
            self.quality = quality
        }

        /// The element as it is sent: the coding, then `;q=` and the weight unless it is 1.
        var fieldValue: String {
            coding.fieldValue + quality.weightSuffix
        }
    }
}

extension AcceptEncoding.Preference {
    /// Reads `codings [ weight ]` (RFC 9110 §12.5.3).
    static func parser() -> some Parser<Substring.UTF8View, AcceptEncoding.Preference> {
        Parse { (coding: AcceptEncoding.Coding, quality: QualityValue) in
            AcceptEncoding.Preference(coding: coding, quality: quality)
        } with: {
            AcceptEncoding.Coding.parser()
            OptionalWeight()
        }
    }
}
