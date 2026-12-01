#if canImport(Darwin)
import Foundation
import HTTPTypes
import RESTService

// An enum of the two kinds of transfer, each with the result its work would have given, rather than
// a struct with an optional response beside an optional error, which could disagree. The request and
// the file are what a caller has to tell one transfer from another once the work that started it is
// gone: the system keeps both with the task across launches.
/// A transfer a background session finished with no work in this process waiting for it, such as
/// one started before the app was last terminated.
///
/// ``RESTServiceBackgroundSession/completedTransfers`` gives one for each such transfer.
public enum BackgroundTransfer: Sendable {
    /// An upload of the file at `fileURL`, sent as `request`, that gave `result`.
    ///
    /// `result` holds what ``RESTServiceBackgroundSession/upload(_:method:fromFile:requestModifier:)``
    /// gives or throws for it.
    case upload(request: HTTPRequest, fileURL: URL, result: Result<RESTServiceResponse, any Error>)
    /// A download to `destination`, sent as `request`, that gave `result`.
    ///
    /// `result` holds what ``RESTServiceBackgroundSession/download(_:method:to:requestModifier:)``
    /// gives or throws for it. On success, the file is at `destination` when this arrives.
    case download(request: HTTPRequest, destination: URL, result: Result<RESTServiceDownloadResponse, any Error>)
}
#endif
