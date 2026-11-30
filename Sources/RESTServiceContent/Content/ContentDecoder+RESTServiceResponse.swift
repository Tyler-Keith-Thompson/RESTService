import Foundation
import RESTService
import HTTPTypes

// The one place a response's content is checked and decoded, so the operator and a `map` over
// outputs (a page of `Pages`) throw the same errors. It takes the whole output, as
// TopLevelDecoder's `decode(_:from:)` takes its input, because the checks need the response
// beside the data.
extension ContentDecoder {
    /// Decodes a response's content into a value of `type`, once its `Content-Type` says this
    /// decoder reads it.
    ///
    /// ```swift
    /// let accounts = Pages(startingAt: url) { client.get($0) }
    ///     .map { try JSONDecoder().decode([Account].self, from: $0) }
    /// ```
    ///
    /// The content is checked in this order, and decoded only when every check passes:
    ///
    /// 1. A 1xx, 204, 205 or 304 status, or zero-length content, throws
    ///    ``ContentDecodingError/noContent``: RFC 9110 §6.4.1 says 1xx, 204 and 304 responses
    ///    never include content, and §15.3.6 that a server MUST NOT send content in a 205.
    /// 2. A `Content-Type` that doesn't parse throws ``ContentDecodingError/malformedContentType``.
    /// 3. A media type ``canDecode(_:)`` refuses throws
    ///    ``ContentDecodingError/unsupportedMediaType(_:)`` with it. A response without a
    ///    `Content-Type` is read as `application/octet-stream`, as RFC 9110 §8.3 lets a recipient
    ///    assume, and is never sniffed.
    /// 4. The decoder decodes the content; whatever it throws, a ``ContentDecodingError``
    ///    included, becomes ``ContentDecodingError/decodingFailed(_:)`` carrying that error.
    ///
    /// - Parameters:
    ///   - type: The type to decode the content into.
    ///   - output: A request's output: the response's content, the response and its URL.
    /// - Returns: The decoded value.
    /// - Throws: ``ContentDecodingError`` when the content isn't decoded.
    public func decode<T: Decodable>(_ type: T.Type, from output: RESTServiceResponse) throws(ContentDecodingError) -> T {
        let data = try output.response.content(output.data, decodableBy: self)
        do {
            return try decode(type, from: data)
        } catch {
            throw .decodingFailed(error)
        }
    }
}

extension HTTPResponse {
    /// `data`, the response's content, once it is there and labeled with a media type `decoder`
    /// reads.
    fileprivate func content(_ data: Data, decodableBy decoder: some ContentDecoder) throws(ContentDecodingError) -> Data {
        guard status.includesContent, !data.isEmpty else { throw .noContent }
        let mediaType: MediaType
        do {
            mediaType = try headerFields.value(MediaType.self) ?? .applicationOctetStream
        } catch {
            throw .malformedContentType
        }
        guard decoder.canDecode(mediaType) else { throw .unsupportedMediaType(mediaType) }
        return data
    }
}

extension HTTPResponse.Status {
    /// Whether a response with this status can include content: not a 1xx, 204 or 304 (RFC 9110
    /// §6.4.1), nor a 205, which a server MUST NOT send content in (§15.3.6).
    fileprivate var includesContent: Bool {
        kind != .informational && ![204, 205, 304].contains(code)
    }
}
