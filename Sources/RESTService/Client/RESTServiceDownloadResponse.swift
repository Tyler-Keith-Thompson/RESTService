import Foundation
import HTTPTypes

// Named after Alamofire's DownloadResponse. A type rather than a tuple, as RESTServiceResponse is:
// each member gets a doc comment, and it is the output a mock's stubbed work gives.
/// The answer to a download: the response's status and header fields, the URL it came from, and
/// the file its body was written to.
public struct RESTServiceDownloadResponse: Hashable, Sendable {
    /// The response's status and header fields.
    public let response: HTTPResponse
    /// The URL the response came from: the one a redirect ended at, or the request's URL when it
    /// wasn't redirected.
    public let url: URL
    /// The file the body was written to, the download's destination; `nil` when the status wasn't
    /// 2xx, so nothing was written and the destination is as it was.
    public let fileURL: URL?

    /// The answer `response` from `url`, whose body was written to `fileURL`.
    ///
    /// - Parameters:
    ///   - response: The response's status and header fields.
    ///   - url: The URL the response came from, after any redirects.
    ///   - fileURL: The file the body was written to, or `nil` for none.
    public init(response: HTTPResponse, url: URL, fileURL: URL?) {
        self.response = response
        self.url = url
        self.fileURL = fileURL
    }
}
