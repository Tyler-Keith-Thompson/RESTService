internal import Parsing

extension AcceptLanguage {
    /// One element of an `Accept-Language` field (RFC 9110 §12.5.4): a language range and its
    /// weight, `language-range [ weight ]`.
    public struct Preference: Hashable, Sendable {
        /// The languages the preference is for.
        public let languageRange: LanguageRange
        /// How much the languages are preferred: 1000 thousandths when the element has no `q`
        /// (RFC 9110 §12.4.2), and 0 when they are not acceptable.
        public let quality: QualityValue

        /// A preference for `languageRange` weighted `quality`.
        ///
        /// - Parameters:
        ///   - languageRange: The languages the preference is for.
        ///   - quality: The weight. A weight of 1000 thousandths is sent with no `q`, which
        ///     RFC 9110 §12.4.2 reads as 1.
        public init(languageRange: LanguageRange, quality: QualityValue) {
            self.languageRange = languageRange
            self.quality = quality
        }

        /// The element as it is sent: the language range, then `;q=` and the weight unless it is
        /// 1.
        var fieldValue: String {
            languageRange.fieldValue + quality.weightSuffix
        }
    }
}

extension AcceptLanguage.Preference {
    /// Reads `language-range [ weight ]` (RFC 9110 §12.5.4).
    static func parser() -> some Parser<Substring.UTF8View, AcceptLanguage.Preference> {
        Parse(AcceptLanguage.Preference.init(languageRange:quality:)) {
            LanguageRange.parser()
            OptionalWeight()
        }
    }
}
