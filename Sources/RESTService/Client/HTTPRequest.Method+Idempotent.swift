import HTTPTypes

// Internal, shared by the operators that retry a request on their own, so each reads RFC 9110's
// list from one place. Kept off the public API: HTTPTypes owns the method type, and a caller
// asking whether a method is idempotent is better served by the RFC than by a property here.
extension HTTPRequest.Method {
    /// Whether RFC 9110 §9.2.2 calls the method idempotent: PUT, DELETE, and the safe methods
    /// GET, HEAD, OPTIONS and TRACE (§9.2.1). An extension method isn't.
    var isIdempotent: Bool {
        [.get, .head, .options, .trace, .put, .delete].contains(self)
    }
}
