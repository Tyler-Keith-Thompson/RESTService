import HTTPTypes

// Package access, so the client and RESTServiceURLSession's background session read the rules
// RFC 9110 sets on a request's content from one place. Both check the request the modifier
// returned, as the modifier may change the method or set a Content-Type.
extension HTTPRequest {
    /// Throws when RFC 9110 doesn't let this request carry content and `carriesContent` says it
    /// does. Content is the body's octets (§6.4), so an empty body is no content.
    ///
    /// - Parameter carriesContent: Whether the request is sent with content.
    /// - Throws: ``RESTServiceError/invalidRequest`` for a TRACE with content (§9.3.8), or an
    ///   OPTIONS with content whose `Content-Type` is missing or isn't a valid ``MediaType``
    ///   (§9.3.7).
    /// - Complexity: O(*n*) in the size of the header fields.
    package func checkContent(carryingContent carriesContent: Bool) throws(RESTServiceError) {
        guard carriesContent else { return }
        // §9.3.8: "A client MUST NOT send content in a TRACE request."
        guard method != .trace else { throw .invalidRequest }
        // §9.3.7: "A client that generates an OPTIONS request containing content MUST send a
        // valid Content-Type header field describing the representation media type." Two
        // Content-Type lines join into one value that isn't a media type, so they throw too:
        // Content-Type isn't a list, and §5.3 says a sender "MUST NOT generate multiple field
        // lines with the same name" for such a field.
        guard method != .options || (try? headerFields.value(MediaType.self)) != nil else { throw .invalidRequest }
    }
}
