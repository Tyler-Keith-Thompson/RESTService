import Foundation
import HTTPTypes

// One spelling without a modifier, with GET by default, as `upload(_:method:fromFile:)` sits
// beside its requirement.
extension RESTService {
    /// A request with `method` to `url`, sent unchanged, whose response's body is written to the
    /// file at `destination` as it arrives.
    ///
    /// ```swift
    /// let download = try await client.download(url, to: destination).execute()
    /// ```
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - method: The request's method; GET by default.
    ///   - destination: The file to write the body to. Its directory must exist.
    /// - Returns: Work that sends the request each time it is executed, until it is cancelled, and
    ///   gives a ``RESTServiceDownloadResponse``. It throws as
    ///   ``download(_:method:to:requestModifier:)`` does.
    public func download(_ url: URL, method: HTTPRequest.Method = .get, to destination: URL) -> any AsynchronousUnitOfWork<RESTServiceDownloadResponse> {
        download(url, method: method, to: destination, requestModifier: { $0 })
    }
}
