import Foundation
import HTTPTypes

// One spelling without a modifier, with POST by default, as `request(_:method:body:)` sits beside
// the buffered requirement: an extension method with the requirement's own signature would become
// its default implementation, which a mock would never reach.
extension RESTService {
    /// A request with `method` to `url` whose body is the file at `fileURL`, read from disk as it
    /// is sent, sent unchanged.
    ///
    /// ```swift
    /// let output = try await client.upload(url, method: .put, fromFile: recording).execute()
    /// ```
    ///
    /// - Parameters:
    ///   - url: The URL to send the request to.
    ///   - method: The request's method; POST by default.
    ///   - fileURL: The file to send.
    /// - Returns: Work that sends the file each time it is executed, until it is cancelled, and
    ///   gives a ``RESTServiceResponse``. It throws as
    ///   ``upload(_:method:fromFile:requestModifier:)`` does.
    public func upload(_ url: URL, method: HTTPRequest.Method = .post, fromFile fileURL: URL) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        upload(url, method: method, fromFile: fileURL, requestModifier: { $0 })
    }
}
