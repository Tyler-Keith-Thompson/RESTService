#if canImport(Darwin)
import Afluent
import Foundation
import HTTPTypes
import Mockable
import RESTService

// A protocol of its own beside RESTService rather than a transport: a background session can't
// stream a body through a transport's `stream`, as the system carries out its transfers from files
// and reports them to a delegate, and its transfers outlive the work that started them. So it
// offers the client's file transfers alone, plus what only a background session has: transfers
// finished after a relaunch, and the end of the system's events.
/// Uploads and downloads that a background `URLSession` carries out, which go on while the app is
/// suspended or terminated, as Afluent units of work.
///
/// Resolve one from ``DependencyInjection/Container/RESTServiceBackgroundSession`` with a
/// ``BackgroundSessionConfiguration``. Each resolution in the same container with the same
/// identifier reaches the same session. A process may have only one session for an identifier,
/// so resolve it in one container, such as `Container.default`.
///
/// The system carries out each transfer: the work that starts one waits for it to finish, and
/// gives what the client's ``/RESTService/RESTService/upload(_:method:fromFile:requestModifier:)`` and
/// ``/RESTService/RESTService/download(_:method:to:requestModifier:)`` give. A transfer whose work is
/// gone, because the app was terminated while the system carried it out, arrives instead through
/// ``completedTransfers`` once the app makes the session again.
///
/// Each transfer's request carries the configuration's ``BackgroundSessionConfiguration/userAgent``,
/// `User-Agent: RESTService` by default, as the client's requests do, unless the request modifier
/// replaces or removes it. With none, the system sends the session's own `User-Agent`.
///
/// To mock the session, stub each requirement a consumer uses with a `MockRESTServiceBackgroundSession`.
@Mockable // Mocks are compiled out of release builds.
public protocol RESTServiceBackgroundSession: Sendable {
    // Named after URLSession's `uploadTask(with:fromFile:)` and the client's `upload`, with its
    // POST by default.
    /// An upload of the file at `fileURL`, sent with `method` to `url` and changed by
    /// `requestModifier`, that the system carries out in the background.
    ///
    /// The system reads the file as it sends it, and may send it while the app is suspended or
    /// terminated, so leave the file in place until the upload has finished. The response's body
    /// is collected. Read the upload's progress, while this process waits for it, with
    /// ``/RESTService/Afluent/AsynchronousUnitOfWork/transferEvents()``.
    ///
    /// The system follows redirects itself in a background session, without asking, so a redirect
    /// to another origin keeps the request's header fields, unlike the client's.
    ///
    /// - Parameters:
    ///   - url: The absolute URL to send the request to.
    ///   - method: The request's method.
    ///   - fileURL: The file to send. A transfer that finishes after a relaunch is told apart by it.
    ///   - requestModifier: Runs on every execution, before the request is handed to the system,
    ///     given the request built from `url` and `method`, whose only header field is the
    ///     configuration's ``BackgroundSessionConfiguration/userAgent``, if it has one. The
    ///     method, target and header fields it returns are the ones sent, so a `User-Agent` it sets
    ///     replaces the configuration's, and one it removes isn't sent.
    /// - Returns: Work that hands the upload to the system each time it is executed, until it is
    ///   cancelled, waits for it to finish, and gives a ``/RESTService/RESTServiceResponse``. It
    ///   throws:
    ///   - ``/RESTService/FileTransferError/fileReadNoSuchFile`` when there is no file at
    ///     `fileURL`, and ``/RESTService/FileTransferError/fileReadUnknown`` when it isn't a regular
    ///     file or can't be read, before anything is sent;
    ///   - ``/RESTService/RESTServiceError/invalidRequest`` when `url` has no scheme, or the request
    ///     `requestModifier` returns is a CONNECT or a TRACE (RFC 9110 §9.3.6, §9.3.8), an OPTIONS
    ///     without a `Content-Type` that is a valid ``/RESTService/MediaType`` (§9.3.7), or has no
    ///     host;
    ///   - whatever `requestModifier` throws, unchanged;
    ///   - ``/RESTService/HTTPClientError`` for a 4xx and ``/RESTService/HTTPServerError`` for a 5xx,
    ///     or as a 500 for a status outside 100 through 599 (RFC 9110 §15);
    ///   - ``/RESTService/RESTServiceError/transportFailed(_:request:)`` when the transfer fails,
    ///     and ``/RESTService/RESTServiceError/notHTTPResponse`` when the answer isn't an HTTP
    ///     response;
    ///   - `CancellationError` when the execution is cancelled, which cancels the upload, and from
    ///     every execution after that.
    func upload(
        _ url: URL,
        method: HTTPRequest.Method,
        fromFile fileURL: URL,
        requestModifier: @escaping RESTService.RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceResponse>

    // Named after URLSession's `downloadTask(with:)` and the client's `download`, with its GET by
    // default.
    /// A download of the response to a request with `method` to `url`, changed by
    /// `requestModifier`, that the system carries out in the background and writes to the file at
    /// `destination`.
    ///
    /// The system writes the body to a file of its own as it arrives. When the status is 2xx, that
    /// file replaces whatever is at `destination` in one step, before the work or
    /// ``completedTransfers`` hears of it; any other status leaves `destination` as it was. Read the
    /// download's progress, while this process waits for it, with
    /// ``/RESTService/Afluent/AsynchronousUnitOfWork/transferEvents()``.
    ///
    /// The system follows redirects itself in a background session, without asking, so a redirect
    /// to another origin keeps the request's header fields, unlike the client's.
    ///
    /// - Parameters:
    ///   - url: The absolute URL to send the request to.
    ///   - method: The request's method.
    ///   - destination: The file to write the body to. Its directory must exist. A transfer that
    ///     finishes after a relaunch is told apart by it.
    ///   - requestModifier: Runs on every execution, before the request is handed to the system,
    ///     as it does for ``upload(_:method:fromFile:requestModifier:)``.
    /// - Returns: Work that hands the download to the system each time it is executed, until it is
    ///   cancelled, waits for it to finish, and gives a ``/RESTService/RESTServiceDownloadResponse``
    ///   whose `fileURL` is `destination` for a 2xx and `nil` otherwise. It throws:
    ///   - ``/RESTService/FileTransferError/fileWriteUnknown`` when `destination` isn't a file URL
    ///     or its directory doesn't exist or can't be written to, before anything is sent, and when
    ///     a 2xx's body can't be moved onto `destination`;
    ///   - ``/RESTService/RESTServiceError/invalidRequest`` when `url` has no scheme, or the request
    ///     `requestModifier` returns is a CONNECT (RFC 9110 §9.3.6) or has no host;
    ///   - whatever `requestModifier` throws, unchanged;
    ///   - ``/RESTService/HTTPClientError`` for a 4xx and ``/RESTService/HTTPServerError`` for a 5xx,
    ///     or as a 500 for a status outside 100 through 599 (RFC 9110 §15), carrying up to 1 MiB of
    ///     the body;
    ///   - ``/RESTService/RESTServiceError/transportFailed(_:request:)`` when the transfer fails,
    ///     and ``/RESTService/RESTServiceError/notHTTPResponse`` when the answer isn't an HTTP
    ///     response;
    ///   - `CancellationError` when the execution is cancelled, which cancels the download, and
    ///     from every execution after that. A download whose body was moved before the
    ///     cancellation reached it leaves the file at `destination`.
    func download(
        _ url: URL,
        method: HTTPRequest.Method,
        to destination: URL,
        requestModifier: @escaping RESTService.RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceDownloadResponse>

    // A subscription the session holds from the moment it is made, read through Afluent's
    // AsyncIteratorSequence, rather than an AsyncStream: the session delivers an earlier launch's
    // transfers as soon as it exists, before any reader, and a reader whose task is cancelled (a
    // view's `.task` that ends) would end an AsyncStream for good, losing the transfers after it.
    // A subscription keeps them for the next reader.
    /// Transfers that finished with no work in this process waiting for them, such as those an
    /// earlier launch started, in the order they finished.
    ///
    /// The session delivers such transfers as soon as it is made, and keeps each until it is read,
    /// so none is lost to a reader that starts late or stops and starts again. A download's file
    /// has already been moved to its destination when it arrives. Tell transfers apart by their
    /// request and file.
    ///
    /// ```swift
    /// for try await transfer in session.completedTransfers {
    ///     guard case .upload(_, let fileURL, .success) = transfer else { continue }
    ///     try FileManager.default.removeItem(at: fileURL)
    /// }
    /// ```
    ///
    /// Read it from one task at a time. Cancelling the task reading it throws `CancellationError`
    /// from that read alone; a later read gets what finished meanwhile. A read made while another
    /// is waiting throws `SubjectSubscription.ConcurrentNext`.
    var completedTransfers: AsyncIteratorSequence<SubjectSubscription<BackgroundTransfer>> { get }

    // A unit of work rather than taking the system's completion handler and calling it: SwiftUI's
    // `.backgroundTask(.urlSession(_:))` hands over no handler, but awaits its closure, and the app
    // delegate calls its handler once the work has finished, on the main actor it runs on, as
    // Apple asks. Storing the handler in the session was rejected, as it would be a store of
    // closures that this work makes unnecessary.
    /// Work that finishes once the session has delivered the events the system woke or launched the
    /// app for.
    ///
    /// When the system has events for a background session, it wakes or launches the app and says
    /// so: through the app delegate's `application(_:handleEventsForBackgroundURLSession:completionHandler:)`,
    /// or SwiftUI's `.backgroundTask(.urlSession(_:))`. Resolve the session for that identifier
    /// there, so it exists to receive the events, and wait for this work before telling the system
    /// the app is done, as the system may suspend the app as soon as it hears that.
    ///
    /// ```swift
    /// .backgroundTask(.urlSession("com.example.transfers")) {
    ///     try? await Container.backgroundTransfers().eventsDelivered().execute()
    /// }
    /// ```
    ///
    /// - Returns: Work that finishes when the session next delivers the system's events, or at
    ///   once when it delivered them since the last execution finished. It throws
    ///   `CancellationError` when the execution is cancelled.
    func eventsDelivered() -> any AsynchronousUnitOfWork<Void>
}

// One spelling without a modifier each, as the client has, rather than a default for the
// requirement's modifier, which a mock would never reach.
extension RESTServiceBackgroundSession {
    /// An upload of the file at `fileURL`, sent with `method` to `url` unchanged, that the system
    /// carries out in the background.
    ///
    /// ```swift
    /// let output = try await session.upload(url, method: .put, fromFile: recording).execute()
    /// ```
    ///
    /// - Parameters:
    ///   - url: The absolute URL to send the request to.
    ///   - method: The request's method; POST by default.
    ///   - fileURL: The file to send.
    /// - Returns: Work that gives a ``/RESTService/RESTServiceResponse``. It throws as
    ///   ``upload(_:method:fromFile:requestModifier:)`` does.
    public func upload(_ url: URL, method: HTTPRequest.Method = .post, fromFile fileURL: URL) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        upload(url, method: method, fromFile: fileURL, requestModifier: { $0 })
    }

    /// A download of the response to a request with `method` to `url`, sent unchanged, that the
    /// system carries out in the background and writes to the file at `destination`.
    ///
    /// ```swift
    /// let download = try await session.download(url, to: destination).execute()
    /// ```
    ///
    /// - Parameters:
    ///   - url: The absolute URL to send the request to.
    ///   - method: The request's method; GET by default.
    ///   - destination: The file to write the body to. Its directory must exist.
    /// - Returns: Work that gives a ``/RESTService/RESTServiceDownloadResponse``. It throws as
    ///   ``download(_:method:to:requestModifier:)`` does.
    public func download(_ url: URL, method: HTTPRequest.Method = .get, to destination: URL) -> any AsynchronousUnitOfWork<RESTServiceDownloadResponse> {
        download(url, method: method, to: destination, requestModifier: { $0 })
    }
}
#endif
