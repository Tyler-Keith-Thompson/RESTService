import Afluent
import Foundation
import HTTPTypes
import OpenAPIRuntime

extension _RESTService {
    // Built on streamRequest, so an upload is built, checked, sent and logged as a streamed request
    // is, and a transport needs nothing new. One chain rather than a nested `execute()` inside a
    // DeferredTask, so the streamed request runs in the execution's own task and inherits what the
    // caller gave it (an executor preference, a priority, task-locals) rather than starting a task
    // of its own.
    func upload(
        _ url: URL,
        method: HTTPRequest.Method,
        fromFile fileURL: URL,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceResponse> {
        let client = self
        // The file is looked at in the work, so each execution sends it as it is then, and a
        // missing file throws from the work rather than when it is built.
        return DeferredTask { try HTTPBody.readingFile(fileURL) }
            .flatMap { body in
                client.streamRequest(url, method: method, body: body, requestModifier: requestModifier) { streamed in
                    RESTServiceResponse(data: try await Data(collecting: streamed.body, upTo: .max), response: streamed.response, url: streamed.url)
                }
                .eraseToAnyUnitOfWork()
            }
    }
}
