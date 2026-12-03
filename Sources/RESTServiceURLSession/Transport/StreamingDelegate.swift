#if canImport(Darwin)
import Afluent
import Foundation
import HTTPTypes
import HTTPTypesFoundation
import OpenAPIRuntime
import RESTService
import Synchronization

/// The task delegate a streamed request is sent with: it hands on the response's head as soon as
/// it arrives and each piece of the body as it arrives, supplies the request's body as it is read,
/// and decides redirects as ``RedirectDelegate`` does.
///
/// URLSession calls it on the session's delegate queue, one call at a time for a task, so the
/// pieces of the body are handed on in the order they arrive.
final class StreamingDelegate: NSObject, URLSessionDataDelegate, Sendable {
    /// What arrived before the body: an HTTP response's status, header fields and URL, or an
    /// answer that isn't an HTTP response.
    enum Head: Sendable {
        /// An HTTP response, and the URL it came from.
        case http(HTTPResponse, URL?)
        /// An answer with no status.
        case notHTTP
    }

    /// The pieces of the response's body, in the order they arrive, ending with the task.
    let chunks: AsyncThrowingStream<HTTPBody.ByteChunk, any Error>
    /// Where the pieces of the response's body go.
    private let received: AsyncThrowingStream<HTTPBody.ByteChunk, any Error>.Continuation
    /// The response's head, once it arrives.
    private let head = SingleValueSubject<Head>()
    /// Decides each redirect.
    private let redirects: RedirectDelegate
    /// The request's body, or `nil` for none.
    private let content: HTTPBody?
    // The task writing the request's body, and the error reading the body threw, if it threw.
    // Behind a Mutex rather than in an actor: URLSession calls the delegate synchronously, and
    // a body that fails reports it from the task writing it, so there is nowhere to await an actor.
    private let upload = Mutex<(pump: Task<Void, Never>?, failure: (any Error)?)>((nil, nil))

    /// A delegate for sending `request` with `content` as its body.
    init(sending request: HTTPRequest, content: HTTPBody?) {
        (chunks, received) = AsyncThrowingStream.makeStream(of: HTTPBody.ByteChunk.self)
        redirects = RedirectDelegate(sending: request, streamingContent: content != nil)
        self.content = content
    }

    /// Waits for the response's head.
    ///
    /// - Throws: The error the task ended with before a head arrived, as URLSession reports it,
    ///   and `CancellationError` when the waiting task is cancelled.
    func response() async throws -> Head {
        try await head.execute()
    }

    /// Cancels `task` when the body stops being read before its end: when the task reading it is
    /// cancelled, or the body is released.
    func cancelOnAbandon(_ task: URLSessionTask) {
        received.onTermination = { termination in
            if case .cancelled = termination {
                task.cancel()
            }
        }
    }

    /// The error a transport throws for `error`, which the task or the body threw: the error the
    /// request's body threw, when it threw one, as that is why the task stopped; otherwise a
    /// `URLError` as a ``RESTService/TransportFailure`` or `CancellationError`, read in the task
    /// that calls this.
    func failure(for error: any Error) -> any Error {
        if let failure = upload.withLock({ $0.failure }) {
            return failure
        }
        return (error as? URLError)?.failure ?? error
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        redirects.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request, completionHandler: completionHandler)
    }

    // Asked for the body when the upload task starts, and again when URLSession has to send the
    // request again (an authentication challenge, a connection that dropped before the response).
    // A body that can be read more than once is read again from its start; one that can't has
    // nothing left, so URLSession fails the task.
    func urlSession(_ session: URLSession, task: URLSessionTask, needNewBodyStream completionHandler: @escaping @Sendable (InputStream?) -> Void) {
        guard let content else { return completionHandler(nil) }
        let stream: InputStream? = upload.withLock { upload in
            guard upload.pump == nil || content.iterationBehavior == .multiple else { return nil }
            upload.pump?.cancel()
            let (stream, pump) = RequestBodyPump.start(reading: content) { [weak self, weak task] error in
                self?.upload.withLock { $0.failure = $0.failure ?? error }
                task?.cancel()
            }
            upload.pump = pump
            return stream
        }
        completionHandler(stream)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        if let httpURLResponse = response as? HTTPURLResponse, let httpResponse = httpURLResponse.receivedHTTPResponse {
            try? head.send(.http(httpResponse, httpURLResponse.url))
        } else {
            try? head.send(.notHTTP)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        received.yield(ArraySlice(data))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        upload.withLock { $0.pump?.cancel() }
        guard let error else {
            // A task that completes without an error has had its response; this only ends a
            // wait that nothing else would.
            try? head.send(.notHTTP)
            received.finish()
            return
        }
        try? head.send(error: error)
        received.finish(throwing: error)
    }
}
#endif
