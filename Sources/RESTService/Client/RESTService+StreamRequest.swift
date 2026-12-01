import Foundation
import HTTPTypes
import OpenAPIRuntime

// One spelling without a modifier, as `request(_:method:body:)` sits beside the buffered
// requirement, with GET and no body by default, so a download reads `streamRequest(url) { … }`
// and an upload names its method and body. Per-method spellings were left out: they would double
// the client's surface for what one argument says.
extension RESTService {
    /// A request with `method` to `url`, carrying `body` as it is read, sent unchanged, whose
    /// response `consumingResponse` reads as it arrives.
    ///
    /// ```swift
    /// let byteCount = try await client.streamRequest(url) { streamed in
    ///     var count = 0
    ///     for try await chunk in streamed.body {
    ///         count += chunk.count
    ///     }
    ///     return count
    /// }.execute()
    /// ```
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - method: The request's method; GET by default.
    ///   - body: The request's body, sent as it is read; none by default.
    ///   - consumingResponse: Runs on every execution that gets a 1xx, 2xx or 3xx status, with the
    ///     response, its body as it arrives and the URL it came from.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives what `consumingResponse` returns. It throws as
    ///   ``streamRequest(_:method:body:requestModifier:consumingResponse:)`` does.
    public func streamRequest<Output: Sendable>(
        _ url: URL,
        method: HTTPRequest.Method = .get,
        body: HTTPBody? = nil,
        consumingResponse: @escaping @Sendable (RESTServiceStreamedResponse) async throws -> Output
    ) -> any AsynchronousUnitOfWork<Output> {
        streamRequest(url, method: method, body: body, requestModifier: { $0 }, consumingResponse: consumingResponse)
    }
}
