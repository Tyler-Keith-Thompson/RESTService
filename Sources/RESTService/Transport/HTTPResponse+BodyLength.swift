import HTTPTypes
import OpenAPIRuntime

extension HTTPResponse {
    // For the transports, which each read the same framing from the head they receive. A response
    // to HEAD, a 1xx, a 204 and a 304 has no content whatever its Content-Length says (RFC 9112
    // §6.3, rule 1), as there the field states the size a GET's content would have
    // (RFC 9110 §8.6). Content-Encoding makes the length the encoded one, which a transport that
    // decodes the content (URLSession does) no longer delivers, so its caller passes `decodes`.
    /// The length of the body this response announces in its `Content-Length`, when it has one
    /// and the transport delivers the body as it was sent.
    ///
    /// - Parameters:
    ///   - method: The method of the request the response answers.
    ///   - decodes: Whether the transport undoes a `Content-Encoding` before delivering the body.
    /// - Returns: `.known` with the announced length, `.known(0)` for a response that has no
    ///   content, and `.unknown` otherwise.
    package func announcedBodyLength(answering method: HTTPRequest.Method, decodingContent decodes: Bool) -> HTTPBody.Length {
        if method == .head || status.kind == .informational || status == .noContent || status == .notModified {
            return .known(0)
        }
        if decodes, headerFields[.contentEncoding] != nil {
            return .unknown
        }
        // Transfer-Encoding overrides Content-Length (RFC 9112 §6.3, rule 3). A list of equal
        // values is one value (RFC 9110 §8.6); a differing or invalid one gives no length.
        if headerFields[.transferEncoding] != nil {
            return .unknown
        }
        let values = Set(headerFields[values: .contentLength])
        guard values.count == 1, let value = values.first, let length = Int64(value), length >= 0 else {
            return .unknown
        }
        return .known(length)
    }
}
