import Foundation
import HTTPTypes
import HTTPTypesFoundation
import OpenAPIRuntime

// A transport wrapping the configured one, rather than a wait and a record in each of the client's
// spellings: both requirements, and so every method, stream, upload and download, pace in this one
// place, and the client still classifies the answer afterwards, so an error status is recorded
// before it is thrown.
/// A transport that sends through another, first waiting out the quota a ``RateLimitPacer``
/// records as spent for the request's origin, then recording what each response reports.
struct PacedTransport: RESTServiceTransport {
    /// The transport that sends.
    let transport: any RESTServiceTransport
    /// The record of spent quota to wait on and add to.
    let pacer: RateLimitPacer

    // Each response is recorded for the origin that answered, its URL after any redirects, as the
    // quota a `RateLimit` field reports is that server's.
    func send(_ request: HTTPRequest, body: Data?) async throws -> RESTServiceResponse {
        if let origin = request.url.map(Origin.init) {
            try await pacer.wait(before: origin)
        }
        let answer = try await transport.send(request, body: body)
        await pacer.record(answer.response, from: Origin(answer.url))
        return answer
    }

    func stream(_ request: HTTPRequest, body: HTTPBody?) async throws -> RESTServiceStreamedResponse {
        if let origin = request.url.map(Origin.init) {
            try await pacer.wait(before: origin)
        }
        let answer = try await transport.stream(request, body: body)
        await pacer.record(answer.response, from: Origin(answer.url))
        return answer
    }
}

extension RESTServiceTransport {
    // Read as each request is sent, in the task executing the work, so the pacer is the one of the
    // `pacingToRateLimit()` work running it, if any; without one the transport is used as it is.
    /// This transport, paced by the current task's ``RateLimitPacer`` when there is one.
    var pacedToRateLimit: any RESTServiceTransport {
        RateLimitPacer.current.map { PacedTransport(transport: self, pacer: $0) } ?? self
    }
}
