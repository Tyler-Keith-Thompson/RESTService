import RESTService

// Two cases carry a payload, departing from the payload-free rule on purpose. `decodingFailed`
// carries the decoder's error, as it alone says what didn't decode (a DecodingError's coding path
// and the key or type that was wrong), and folding a decoder's errors into cases here would copy
// a vocabulary that differs for every format. `unsupportedMediaType` carries the media type the
// response was labeled with, as the operator consumes the response, so the caller has no other
// way to learn what the server sent instead. Neither payload is Hashable, so neither is the error.
/// Why ``Afluent/AsynchronousUnitOfWork/decode(type:decoder:)`` gave no value for a response.
///
/// The cases are checked in order: content, then its media type, then its decoding, so a
/// response with no content throws ``noContent`` whatever its `Content-Type`, and a decoder sees
/// only content it says it reads.
///
/// ```swift
/// do {
///     return try await client.get(url).decode(type: User.self, decoder: JSONDecoder()).execute()
/// } catch ContentDecodingError.decodingFailed(let error as DecodingError) {
///     throw UnreadableUser(error)
/// }
/// ```
public enum ContentDecodingError: Error, Sendable {
    /// The response has no content to decode: its status is 1xx, 204 No Content or 304 Not
    /// Modified, which RFC 9110 §6.4.1 says never include content, or 205 Reset Content, which a
    /// server MUST NOT send content in (§15.3.6), or its content is zero-length, as a HEAD
    /// response's is.
    case noContent
    /// The response's `Content-Type` is not one the decoder reads, so its content was not decoded.
    ///
    /// A response without a `Content-Type` is read as `application/octet-stream`, the type
    /// RFC 9110 §8.3 lets a recipient assume, rather than sniffed, which §8.3 warns can draw
    /// incorrect conclusions and expose additional security risks.
    case unsupportedMediaType(MediaType)
    /// The response's `Content-Type` is not a media type: it breaks RFC 9110 §8.3.1's grammar, or
    /// was sent on more than one line, which §8.3 says recipients handle inconsistently.
    case malformedContentType
    /// The decoder couldn't decode the content, and threw this error: a `DecodingError` from
    /// `JSONDecoder`, or whatever another decoder throws.
    case decodingFailed(any Error)
}
