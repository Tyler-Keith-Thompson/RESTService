/// A content negotiation value RFC 9110 §12 does not allow: an `Accept`, `Accept-Charset`,
/// `Accept-Encoding` or `Accept-Language` field value that doesn't follow its grammar, or a quality
/// value, media range, language range, charset or content coding that can't be sent.
///
/// ``QualityValue/init(thousandths:)``, ``MediaRange/init(type:subtype:parameters:)``,
/// ``LanguageRange/init(subtags:)``, ``AcceptCharset/Preference/init(charset:quality:)``,
/// ``AcceptEncoding/Preference/init(coding:quality:)``, and the `init(_:context:)` of ``Accept``,
/// ``AcceptCharset``, ``AcceptEncoding`` and ``AcceptLanguage`` throw it.
public struct MalformedContentNegotiation: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
