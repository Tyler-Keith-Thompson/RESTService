#if canImport(Darwin)
import Afluent
import Darwin
import DependencyInjection
import Foundation
import HTTPTypes
import HTTPTypesFoundation
import Logging
import RESTService
import Synchronization

/// The delegate of a background session: it hands each finished transfer to the work in this
/// process that started it, or to ``completed`` when no work here waits for it, and reports progress
/// and the end of the system's events.
///
/// A background session takes no completion handlers and no per-task delegates, and its tasks
/// outlive the process, so every transfer, this launch's or an earlier one's, ends here. A task
/// carries what its transfer needs across launches in its `taskDescription`: the file it uploads,
/// or the file a download goes to.
final class BackgroundSessionDelegate: NSObject, URLSessionDataDelegate, URLSessionDownloadDelegate, Sendable {
    /// Transfers that finished with no work in this process waiting for them.
    let completed = PassthroughSubject<BackgroundTransfer>()
    // Behind a Mutex rather than in an actor: URLSession calls the delegate synchronously, and a
    // download's file has to be moved before `didFinishDownloadingTo` returns, so there is
    // nowhere to await an actor. Each lock is held only to read or change the dictionary.
    private let state = Mutex(State())
    // Both resolve as the delegate is made, which is as the background session is made, so they
    // are the ones registered in the container that resolved the session.
    // The delegate holds the session maker, rather than the background session that makes the
    // delegate: the session is made in that type's init, where it can't yet read an injected
    // property of its own, and the delegate is complete by then.
    @ConstructorInjected(Container.RESTServiceLogger) private var logger: Logger
    @ConstructorInjected(Container.RESTServiceBackgroundURLSession)
    private var makeSession: @Sendable (URLSessionConfiguration, any URLSessionDelegate) -> URLSession

    /// A session made from `configuration` that tells this delegate of its transfers, made by
    /// ``DependencyInjection/Container/RESTServiceBackgroundURLSession``.
    func session(with configuration: URLSessionConfiguration) -> URLSession {
        makeSession(configuration, self)
    }

    /// Starts `task`, which transfers the file at `fileURL`, and waits for it to finish.
    ///
    /// - Returns: The finished transfer.
    /// - Throws: `CancellationError` when the waiting task is cancelled, which cancels `task`.
    func run(_ task: URLSessionTask, transferring fileURL: URL) async throws -> BackgroundTransfer {
        task.taskDescription = fileURL.absoluteString
        let finished = SingleValueSubject<BackgroundTransfer>()
        let identifier = task.taskIdentifier
        state.withLock { $0.transfers[identifier] = Transfer(awaiting: finished, reporter: TransferProgressReporter.current) }
        if let request = task.originalRequest {
            logger.debug("Handing background transfer to session", metadata: ["method": "\(request.httpMethod ?? "GET")", "host": "\(request.url?.host ?? "")"])
        }
        return try await withTaskCancellationHandler {
            task.resume()
            return try await finished.execute()
        } onCancel: {
            // Marked first, so the cancellation the task ends with is never taken for a failure.
            state.withLock { $0.transfers[identifier]?.isCancelled = true }
            task.cancel()
        }
    }

    /// Waits until the session has delivered the events the system woke the app for, or returns
    /// at once when it delivered them since the last wait.
    ///
    /// - Throws: `CancellationError` when the waiting task is cancelled.
    func eventsDelivered() async throws {
        let identifier = UUID()
        let waiter: SingleValueSubject<Void>? = state.withLock { state in
            guard !state.hasUnclaimedEvents else {
                state.hasUnclaimedEvents = false
                return nil
            }
            let waiter = SingleValueSubject<Void>()
            state.eventWaiters[identifier] = waiter
            return waiter
        }
        guard let waiter else { return }
        // A cancelled wait is removed, so a delivery with no other wait is kept for the next.
        try await withTaskCancellationHandler {
            try await waiter.execute()
        } onCancel: {
            state.withLock { _ = $0.eventWaiters.removeValue(forKey: identifier) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        report(TransferProgress(completedUnitCount: totalBytesSent, totalUnitCount: totalBytesExpectedToSend.knownSize), .upload, of: task)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        report(TransferProgress(completedUnitCount: totalBytesWritten, totalUnitCount: totalBytesExpectedToWrite.knownSize), .download, of: downloadTask)
    }

    // An upload's response body arrives here, a piece at a time.
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        state.withLock { $0.transfers[dataTask.taskIdentifier, default: Transfer()].received.append(data) }
    }

    // The system removes the file at `location` once this returns, so it is moved, or an error
    // status's body read from it, before then.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let written = downloadTask.write(location)
        state.withLock { $0.transfers[downloadTask.taskIdentifier, default: Transfer()].written = written }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let transfer = state.withLock { $0.transfers.removeValue(forKey: task.taskIdentifier) } ?? Transfer()
        // Every task of the session was made by `run`, which gives it a request and a file URL, so
        // this holds; were it not to, there would be no file to tell the caller of.
        guard let finished = task.finished(with: error, transfer) else {
            logger.error("Background transfer finished without the request or file it was started with")
            // So work waiting for it ends rather than hanging: the request it handed over can't be
            // read back.
            try? transfer.awaiting?.send(error: RESTServiceError.invalidRequest)
            return
        }
        if let awaiting = transfer.awaiting {
            // The work may have been cancelled already, which completed the subject.
            try? awaiting.send(finished)
            return
        }
        logger.info("Background transfer finished with no work waiting for it")
        completed.send(finished)
    }

    // A wait that came first has its events delivered; with none waiting, the next wait returns at
    // once, as the app may hand the system's completion handler over only after the session,
    // which it has just made, delivered them. A wait cancelled after the waits were taken has
    // completed its subject with CancellationError, and a send to a cancelled subject neither
    // throws nor reaches anyone, so it is told by `isCompleted`; when no wait taken is still
    // waiting, the delivery goes to the waits made since, or is kept for the next. The loop ends,
    // as each pass takes only the waits made since the one before.
    //
    // Two edges remain. A wait cancelled between its `isCompleted` and its send counts as reached,
    // so that delivery is lost; the window is those two calls. And a delivery no wait claims, as
    // when the app's wait was cancelled before the session delivered the events, stays kept, so
    // the wait of a later wake returns at once, possibly before that wake's events arrive.
    // Clearing it when a later transfer finishes was rejected: the session the app makes at launch
    // can deliver an earlier launch's events before the app waits, and a transfer finishing in
    // between would then hold that wait, and the system's handler, until the next wake. Returning
    // early costs less.
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        while true {
            let waiters = state.withLock { state in
                let waiters = state.eventWaiters.values
                state.eventWaiters = [:]
                state.hasUnclaimedEvents = waiters.isEmpty
                return waiters
            }
            guard !waiters.isEmpty else { return }
            // Sent to every wait still waiting, not only until one is reached, so each finishes.
            let reached = waiters.reduce(false) { reached, waiter in
                guard !waiter.isCompleted else { return reached }
                try? waiter.send()
                return true
            }
            if reached { return }
        }
    }
}

extension BackgroundSessionDelegate {
    /// What the delegate knows of the transfers in flight, and of the system's events.
    fileprivate struct State {
        var transfers: [Int: Transfer] = [:]
        /// The waits for the end of the system's events, each by an identifier of its own.
        var eventWaiters: [UUID: SingleValueSubject<Void>] = [:]
        /// Whether the session delivered the system's events with no wait for them.
        var hasUnclaimedEvents = false
    }

    // Reports only to the work in this process that started the transfer: a transfer from an
    // earlier launch has no one reading its progress.
    fileprivate func report(_ progress: TransferProgress, _ direction: TransferProgressReporter.Direction, of task: URLSessionTask) {
        let reporter = state.withLock { $0.transfers[task.taskIdentifier]?.reporter }
        reporter?.report(progress, direction)
    }
}

/// One transfer in flight, as the delegate has heard of it.
private struct Transfer {
    /// The work in this process waiting for the transfer, if any.
    var awaiting: SingleValueSubject<BackgroundTransfer>?
    /// Where that work's progress goes, if anywhere.
    var reporter: TransferProgressReporter?
    /// Whether the work cancelled the transfer.
    var isCancelled = false
    /// An upload's response body, so far.
    var received = Data()
    /// What a download did with its file, once it has finished downloading.
    var written: WrittenDownload?
}

/// What a finished download did with the file the system wrote its body to.
private enum WrittenDownload {
    /// A 2xx's body was moved onto the destination.
    case moved
    /// A 2xx's body couldn't be moved onto the destination.
    case notMoved
    /// A 4xx's or 5xx's body, read for the error it throws.
    case errorBody(Data)
    /// Any other status's body, which isn't the resource, so it wasn't kept.
    case discarded
}

extension URLSessionTask {
    // As the client classifies a response: a 4xx or 5xx throws, carrying the request, the response,
    // its body and the URL, and a code outside 100 through 599 throws as a 500 (RFC 9110 §15); a
    // HEAD response's body is empty (RFC 9110 §9.3.2); a URLError is a
    // TransportFailure stated with the request. Built here rather than through the client, since the
    // system, not a transport, sent the request, and the work that would have read the answer may
    // be gone.
    fileprivate func finished(with error: (any Error)?, _ transfer: Transfer) -> BackgroundTransfer? {
        guard let sent = originalRequest, let sentURL = sent.url, let request = sent.httpRequest,
            let fileURL = taskDescription.flatMap(URL.init(string:)), fileURL.isFileURL
        else { return nil }
        func answer() throws -> (response: HTTPResponse, url: URL) {
            if transfer.isCancelled { throw CancellationError() }
            if let error {
                // Read outside any task, so a cancelled URLError is the failure `other`: the work
                // that could have cancelled it marked the transfer cancelled.
                let failure = (error as? URLError)?.failure ?? error
                throw (failure as? TransportFailure).map { RESTServiceError.transportFailed($0, request: request) } ?? failure
            }
            guard let httpURLResponse = response as? HTTPURLResponse, let response = httpURLResponse.httpResponse else {
                throw RESTServiceError.notHTTPResponse
            }
            return (response, httpURLResponse.url ?? sentURL)
        }
        func checked(_ response: HTTPResponse, _ data: Data, _ url: URL) throws {
            let body = request.method == .head ? Data() : data
            switch response.status.kind {
            // The initializers throw only for a status outside their class, which this switch rules out.
            case .clientError: throw try HTTPClientError(request: request, response: response, data: body, url: url)
            case .serverError: throw try HTTPServerError(request: request, response: response, data: body, url: url)
            case .invalid: throw try HTTPServerError(request: request, invalidStatusResponse: response, data: body, url: url)
            case .informational, .successful, .redirection: break
            }
        }
        guard self is URLSessionDownloadTask else {
            return .upload(request: request, fileURL: fileURL, result: Result {
                let (response, url) = try answer()
                try checked(response, transfer.received, url)
                return RESTServiceResponse(data: request.method == .head ? Data() : transfer.received, response: response, url: url)
            })
        }
        return .download(request: request, destination: fileURL, result: Result {
            let (response, url) = try answer()
            switch transfer.written {
            case .moved:
                return RESTServiceDownloadResponse(response: response, url: url, fileURL: fileURL)
            case .errorBody(let data):
                try checked(response, data, url)
                return RESTServiceDownloadResponse(response: response, url: url, fileURL: nil)
            case .discarded:
                return RESTServiceDownloadResponse(response: response, url: url, fileURL: nil)
            case .notMoved, nil:
                // An error status still throws its error, with no body to carry.
                try checked(response, Data(), url)
                guard response.status.kind == .successful else {
                    return RESTServiceDownloadResponse(response: response, url: url, fileURL: nil)
                }
                throw FileTransferError.fileWriteUnknown
            }
        })
    }
}

extension URLSessionDownloadTask {
    // Only a 2xx is kept, as the client's download keeps only a 2xx: a 304 or an unfollowed
    // redirect has no representation of the resource, and writing its body would replace the file
    // the caller already has.
    fileprivate func write(_ location: URL) -> WrittenDownload {
        guard let status = (response as? HTTPURLResponse).map({ HTTPResponse.Status(code: $0.statusCode) }) else { return .discarded }
        switch status.kind {
        case .successful:
            guard let destination = taskDescription.flatMap(URL.init(string:)), destination.isFileURL,
                destination.replace(with: location)
            else { return .notMoved }
            return .moved
        // A code outside 100 through 599 is handled as a 5xx (RFC 9110 §15), so its body is the
        // error's too.
        case .clientError, .serverError, .invalid:
            return .errorBody(location.prefix(Self.errorBodyLimit))
        case .informational, .redirection:
            return .discarded
        }
    }

    // 1 MiB, as the client keeps of an error's body: far more than a problem description needs.
    private static let errorBodyLimit = 1_048_576
}

extension URL {
    // The system's file is first moved beside the destination, which copies it when the two are on
    // different volumes, then renamed onto it, as the client's download is: rename(2) replaces the
    // destination in one step, so it holds either what it held before or the whole body. Moving
    // straight onto the destination was rejected: FileManager's `moveItem` refuses one that exists,
    // and removing it first would leave a moment with neither file.
    fileprivate func replace(with file: URL) -> Bool {
        let beside = deletingLastPathComponent().appendingPathComponent(".\(lastPathComponent).\(UUID().uuidString).download")
        do {
            try FileManager.default.moveItem(at: file, to: beside)
        } catch {
            return false
        }
        let renamed = beside.withUnsafeFileSystemRepresentation { from in
            withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { return false }
                return rename(from, to) == 0
            }
        }
        guard renamed else {
            try? FileManager.default.removeItem(at: beside)
            return false
        }
        deletingLastPathComponent().synchronizeDirectory()
        return true
    }

    // At most `maxLength` bytes from the file's start; none when it can't be read.
    fileprivate func prefix(_ maxLength: Int) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: self) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: maxLength)) ?? Data()
    }
}

extension Int64 {
    // URLSession gives NSURLSessionTransferSizeUnknown, -1, for a size it doesn't know.
    fileprivate var knownSize: Int64? {
        self >= 0 ? self : nil
    }
}
#endif
