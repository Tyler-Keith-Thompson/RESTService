import Afluent
import Foundation
import RESTService
import HTTPTypes

extension AsynchronousUnitOfWork where Success == RESTServiceResponse {
    // Named after Afluent's `decode(type:decoder:)`, so decoding a response reads as decoding any
    // other data; it differs in checking the content first. One `tryMap` over
    // `ContentDecoder.decode(_:from:)`, so the operator and a `map` over outputs share one
    // checked path, and the upstream's errors, cancellation included, pass through unchanged
    // while only the decoder's are wrapped. Setting `Accept` from the decoder was left out:
    // an operator runs after the request is built, so it can't change the request, and a service
    // sets `Accept` once in its configuration's header fields.
    /// Decodes the response's content into a value of `type` with `decoder`, once its
    /// `Content-Type` says the decoder reads it.
    ///
    /// ```swift
    /// let user = try await client.get(url)
    ///     .decode(type: User.self, decoder: JSONDecoder())
    ///     .execute()
    /// ```
    ///
    /// Only an answer reaches it: a 4xx or 5xx throws ``/RESTService/HTTPClientError`` or
    /// ``/RESTService/HTTPServerError`` first, and so does every other error this work throws,
    /// unchanged. The response's content is checked in this order, and decoded only when every
    /// check passes:
    ///
    /// 1. A 1xx, 204, 205 or 304 status, or zero-length content, throws
    ///    ``ContentDecodingError/noContent``: RFC 9110 §6.4.1 says 1xx, 204 and 304 responses
    ///    never include content, and §15.3.6 that a server MUST NOT send content in a 205.
    /// 2. A `Content-Type` that doesn't parse throws ``ContentDecodingError/malformedContentType``.
    /// 3. A media type the decoder's ``ContentDecoder/canDecode(_:)`` refuses throws
    ///    ``ContentDecodingError/unsupportedMediaType(_:)`` with it. A response without a
    ///    `Content-Type` is read as `application/octet-stream`, as RFC 9110 §8.3 lets a recipient
    ///    assume, and is never sniffed.
    /// 4. The decoder decodes the content; whatever it throws, a ``ContentDecodingError``
    ///    included, becomes ``ContentDecodingError/decodingFailed(_:)`` carrying that error.
    ///
    /// These are the checks of ``ContentDecoder/decode(_:from:)``, which this runs on the output.
    ///
    /// - Parameters:
    ///   - type: The type to decode the content into.
    ///   - decoder: The format to decode it with, such as `JSONDecoder()`.
    /// - Returns: Work that runs this work and gives the decoded value. It throws what this work
    ///   throws, unchanged, ``ContentDecodingError`` when the content isn't decoded, and
    ///   `CancellationError` when it is cancelled.
    public func decode<Value: Decodable & Sendable>(type: Value.Type, decoder: some ContentDecoder) -> some AsynchronousUnitOfWork<Value> {
        tryMap { try decoder.decode(type, from: $0) }
    }
}
