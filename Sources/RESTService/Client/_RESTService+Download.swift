import Afluent
import Foundation
import HTTPTypes

// Only a 2xx is written: a 304 to a conditional request, or a redirect that wasn't followed, has no
// representation of the resource to write, and writing its body would replace the file the caller
// already has. A failed download leaves the destination as it was rather than with part of a body,
// which would look like a whole file to anything that reads it later.
extension _RESTService {
    // Built on streamRequest, as `upload` is, in one chain for the same reason. The partial file is
    // removed by the chain on every way the request ends: its output (after a move, removing it
    // does nothing), its error and its cancellation, each before the execution returns. A
    // cancellation between the file being made and the request starting, which Afluent checks
    // outside any operator's events, is left to PartialDownload's deinit.
    func download(
        _ url: URL,
        method: HTTPRequest.Method,
        to destination: URL,
        requestModifier: @escaping RequestModifier
    ) -> any AsynchronousUnitOfWork<RESTServiceDownloadResponse> {
        let client = self
        // The file the body goes to is made in the work, before the request is sent, so each
        // execution writes a file of its own, and a destination that can't be written to sends
        // nothing.
        return DeferredTask { try PartialDownload(writingTo: destination) }
            .flatMap { partial in
                client.streamRequest(url, method: method, body: nil, requestModifier: requestModifier) { streamed in
                    guard streamed.response.status.kind == .successful else {
                        return RESTServiceDownloadResponse(response: streamed.response, url: streamed.url, fileURL: nil)
                    }
                    for try await chunk in streamed.body {
                        try partial.write(chunk)
                    }
                    // Checked last, before the move, so work cancelled once the body has all
                    // arrived still leaves the destination as it was. After the move the download
                    // has happened, and a cancellation can only change what the work reports.
                    try Task.checkCancellation()
                    try partial.complete()
                    return RESTServiceDownloadResponse(response: streamed.response, url: streamed.url, fileURL: partial.destination)
                }
                .eraseToAnyUnitOfWork()
                .handleEvents(
                    receiveOutput: { _ in partial.discard() },
                    receiveError: { _ in partial.discard() },
                    receiveCancel: { partial.discard() }
                )
            }
    }
}
