#if canImport(Darwin)
import Foundation
import HTTPTypes
import HTTPTypesFoundation
import OpenAPIRuntime
import RESTService

/// One streamed request over a `URLSession`: a data task whose request body is read as it is sent
/// and whose response is returned as soon as its head arrives, with its body arriving after.
struct StreamingExchange {
    /// The session the request goes over.
    let session: URLSession
    /// The request, as the modifier returned it.
    let request: HTTPRequest
    /// The request's body, or `nil` for none.
    let content: HTTPBody?

    /// Sends the request and waits for the response's head.
    ///
    /// - Returns: The response, with a body that arrives as it is read.
    /// - Throws: What the transport's `send` throws, and whatever `content` throws, unchanged.
    func start() async throws -> RESTServiceStreamedResponse {
        var urlRequest = try URLRequest(sending: request, body: nil)
        guard let sentURL = urlRequest.url else { throw RESTServiceError.invalidRequest }
        let delegate = StreamingDelegate(sending: request, content: content)
        // A known length goes as Content-Length, as a Data body's does; otherwise URLSession sends
        // the stream in chunks (RFC 9112 §7.1). A length the request sets is its own.
        if case .known(let length) = content?.length, urlRequest.value(forHTTPHeaderField: "Content-Length") == nil {
            urlRequest.setValue("\(length)", forHTTPHeaderField: "Content-Length")
        }
        // A streamed upload task asks its delegate for the body when it starts, handing it the
        // task, so a body that fails can stop the task it is sent by.
        let task = content == nil ? session.dataTask(with: urlRequest) : session.uploadTask(withStreamedRequest: urlRequest)
        task.delegate = delegate
        delegate.cancelOnAbandon(task)
        let head: StreamingDelegate.Head
        do {
            head = try await withTaskCancellationHandler {
                task.resume()
                return try await delegate.response()
            } onCancel: {
                task.cancel()
            }
        } catch {
            throw delegate.failure(for: error)
        }
        guard case .http(let response, let url) = head else {
            task.cancel()
            throw RESTServiceError.notHTTPResponse
        }
        return RESTServiceStreamedResponse(
            response: response,
            // URLSession undoes a Content-Encoding it understands before handing the body on.
            body: HTTPBody(
                ReceivedBody(delegate: delegate, task: task),
                length: response.announcedBodyLength(answering: request.method, decodingContent: true),
                iterationBehavior: .single
            ),
            // As `send` reads it: never nil for an HTTPURLResponse, and the URL sent stands in.
            url: url ?? sentURL
        )
    }
}
#endif
