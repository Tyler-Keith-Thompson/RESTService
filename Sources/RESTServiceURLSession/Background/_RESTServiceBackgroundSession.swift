#if canImport(Darwin)
import Afluent
import Foundation
import HTTPTypes
import OpenAPIRuntime
import RESTService

// The leading underscore keeps the conformer out of autocomplete, so callers reach for the
// protocol and resolve it from `Container.RESTServiceBackgroundSession`.
struct _RESTServiceBackgroundSession: RESTServiceBackgroundSession {
    /// The background session the transfers go over.
    private let session: URLSession
    /// The session's delegate, which every transfer ends at.
    private let delegate: BackgroundSessionDelegate
    /// The `User-Agent` each transfer's request starts with.
    private let userAgent: UserAgent?
    let completedTransfers: AsyncIteratorSequence<SubjectSubscription<BackgroundTransfer>>

    /// A session made from `configuration`, with the logger and session maker registered in the
    /// current container.
    init(configuration: BackgroundSessionConfiguration) {
        let delegate = BackgroundSessionDelegate()
        self.delegate = delegate
        userAgent = configuration.userAgent
        // Subscribed before the session is made: the session delivers an earlier launch's
        // transfers as soon as it exists, and a subject drops what it is sent with no subscriber.
        completedTransfers = AsyncIteratorSequence(delegate.completed.makeSubscription())
        session = delegate.session(with: configuration.sessionConfiguration)
    }

    func upload(
        _ url: URL,
        method: HTTPRequest.Method,
        fromFile fileURL: URL,
        requestModifier: @escaping RESTService.RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        let session = session
        let delegate = delegate
        let userAgent = userAgent
        // The file is looked at first, as the client's upload looks at it, with the same check, so
        // both throw the same error for the same file and a missing one sends nothing.
        return DeferredTask {
            _ = try HTTPBody.readingFile(fileURL)
            let request = try await URLRequest(sendingInBackground: url, method: method, carryingContent: true, identifyingAs: userAgent, requestModifier)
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
        let userAgent = userAgent
        // The destination is checked first, so one that can't be written to sends nothing: the
        // system would otherwise download the whole body only to find nowhere to put it.
        return DeferredTask {
            try destination.checkedForDownload()
            let request = try await URLRequest(sendingInBackground: url, method: method, carryingContent: false, identifyingAs: userAgent, requestModifier)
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
    // adds every field but the User-Agent. That one seeds the request the modifier receives, as
    // the client's does (RFC 9110 §10.1.5), so the modifier can replace or remove it. CONNECT, and
    // a host-less request, throw in `init(sending:body:)`.
    fileprivate init(
        sendingInBackground url: URL,
        method: HTTPRequest.Method,
        carryingContent carriesContent: Bool,
        identifyingAs userAgent: UserAgent?,
        _ requestModifier: RESTService.RequestModifier
    ) async throws {
        let request = try await requestModifier(try HTTPRequest(method: method, checking: url, headerFields: HTTPFields(identifyingAs: userAgent)))
        // An upload's file is its content, so a TRACE throws, and an OPTIONS needs a valid
        // Content-Type (RFC 9110 §9.3.7, §9.3.8).
        try request.checkContent(carryingContent: carriesContent)
        try request.checkBearerTransportSecurity()
        try self.init(sending: request, body: nil)
    }
}

extension HTTPFields {
    // A few lines alike with the client's `identifying(as:)`, which is private to RESTService:
    // making it public would add API to the core for one caller outside it.
    // Just the User-Agent `userAgent`, or no fields at all with none to add.
    fileprivate init(identifyingAs userAgent: UserAgent?) {
        self.init()
        if let userAgent { setValue(userAgent) }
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
