#if canImport(Darwin)
import Afluent
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import OpenAPIRuntime
import RESTService

// The leading underscore keeps the conformer out of autocomplete, so callers reach for the
// protocol and resolve it from `Container.RESTServiceBackgroundSession`.
struct _RESTServiceBackgroundSession: RESTServiceBackgroundSession {
    /// The background session the transfers go over.
    private let session: URLSession
    /// The session's delegate, which every transfer ends at.
    private let delegate: BackgroundSessionDelegate
    let completedTransfers: AsyncIteratorSequence<SubjectSubscription<BackgroundTransfer>>

    /// A session made from `configuration`, logging to `logger`.
    init(configuration: BackgroundSessionConfiguration, logger: Logger) {
        let delegate = BackgroundSessionDelegate(logger: logger)
        self.delegate = delegate
        // Subscribed before the session is made: the session delivers an earlier launch's
        // transfers as soon as it exists, and a subject drops what it is sent with no subscriber.
        completedTransfers = AsyncIteratorSequence(delegate.completed.makeSubscription())
        session = Container.RESTServiceBackgroundURLSession((configuration.sessionConfiguration, delegate))
    }

    func upload(
        _ url: URL,
        method: HTTPRequest.Method,
        fromFile fileURL: URL,
        requestModifier: @escaping RESTService.RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        let session = session
        let delegate = delegate
        // The file is looked at first, as the client's upload looks at it, with the same check, so
        // both throw the same error for the same file and a missing one sends nothing.
        return DeferredTask {
            _ = try HTTPBody.readingFile(fileURL)
            let request = try await URLRequest(sendingInBackground: url, method: method, carryingContent: true, requestModifier)
            // Checked once the modifier has run, so work cancelled meanwhile hands nothing to the system.
            try Task.checkCancellation()
            return try await delegate.run(session.uploadTask(with: request, fromFile: fileURL), transferring: fileURL)
        }
        .tryMap { finished in
            // `run` gives back the transfer of the task it was handed, an upload task here.
            guard case .upload(_, _, let result) = finished else { throw RESTServiceError.notHTTPResponse }
            return try result.get()
        }
    }

    func download(
        _ url: URL,
        method: HTTPRequest.Method,
        to destination: URL,
        requestModifier: @escaping RESTService.RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceDownloadResponse> {
        let session = session
        let delegate = delegate
        // The destination is checked first, so one that can't be written to sends nothing: the
        // system would otherwise download the whole body only to find nowhere to put it.
        return DeferredTask {
            try destination.checkedForDownload()
            let request = try await URLRequest(sendingInBackground: url, method: method, carryingContent: false, requestModifier)
            // Checked once the modifier has run, so work cancelled meanwhile hands nothing to the system.
            try Task.checkCancellation()
            return try await delegate.run(session.downloadTask(with: request), transferring: destination)
        }
        .tryMap { finished in
            // `run` gives back the transfer of the task it was handed, a download task here.
            guard case .download(_, _, let result) = finished else { throw RESTServiceError.notHTTPResponse }
            return try result.get()
        }
    }

    func eventsDelivered() -> any AsynchronousUnitOfWork<Void> {
        let delegate = delegate
        return DeferredTask { try await delegate.eventsDelivered() }
    }
}

extension URLRequest {
    // As the client builds a request, without its base URL and default header fields, which belong
    // to a client's configuration: so a URL without a scheme can't be sent, and the modifier
    // adds every field. CONNECT, and a host-less request, throw in `init(sending:body:)`.
    fileprivate init(
        sendingInBackground url: URL,
        method: HTTPRequest.Method,
        carryingContent carriesContent: Bool,
        _ requestModifier: RESTService.RequestModifier
    ) async throws {
        let request = try await requestModifier(try HTTPRequest(method: method, checking: url, headerFields: [:]))
        // RFC 9110 §9.3.8: a client MUST NOT send content in a TRACE, and an upload's file is its
        // content.
        guard request.method != .trace || !carriesContent else { throw RESTServiceError.invalidRequest }
        try self.init(sending: request, body: nil)
    }
}

extension URL {
    // The client's download makes its file in the destination's directory before it sends, which
    // finds the same failures; this one writes nothing, as the system writes the body elsewhere.
    fileprivate func checkedForDownload() throws(FileTransferError) {
        let directory = deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard isFileURL,
            FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
            isDirectory.boolValue,
            FileManager.default.isWritableFile(atPath: directory.path)
        else { throw .fileWriteUnknown }
    }
}
#endif
