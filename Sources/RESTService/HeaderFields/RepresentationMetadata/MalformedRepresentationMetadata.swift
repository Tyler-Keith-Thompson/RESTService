/// A representation metadata value RFC 9110 §8 does not allow: a `Content-Encoding`,
/// `Content-Language` or `Content-Location` field value that doesn't follow its grammar, or a
/// content coding or language tag that can't be sent.
///
/// ``ContentCoding/init(_:)``, ``LanguageTag/init(subtags:)``, and the `init(_:context:)` of
/// ``ContentEncoding``, ``ContentLanguage`` and ``ContentLocation`` throw it.
public struct MalformedRepresentationMetadata: Error, Hashable, Sendable {
    /// Creates the error.
    public init() {}
}
