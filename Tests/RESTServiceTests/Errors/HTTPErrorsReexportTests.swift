// This file imports RESTService alone, beside Foundation and Testing, and never HTTPErrors: that it
// compiles is what these tests pin, as RESTService re-exports the package whose errors the client
// throws and whose field values its own build on.

import Foundation
import RESTService
import Testing

@Suite("RESTService re-exports HTTPErrors")
struct HTTPErrorsReexportTests {
    @Test("A file importing only RESTService catches HTTPClientError by its constant and reads the status's field")
    func clientErrorThroughRESTService() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let response = HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: "120"])
        let expected: RetryAfter = .delaySeconds(120)
        func send() throws {
            throw try HTTPClientError(response: response)
        }

        let error = try #require(#expect(throws: HTTPClientError.tooManyRequests) { try send() })
        let actual = try error.response?.headerFields.value(RetryAfter.self, context: receivedAt)
        let actualRateLimited = error.response?.isRateLimited

        #expect(actual == expected)
        #expect(actualRateLimited == true)
    }

    @Test("A file importing only RESTService catches HTTPServerError, NotClientErrorStatus and NotServerErrorStatus as any HTTPError and by type")
    func serverErrorThroughRESTService() throws {
        let response = HTTPResponse(status: .serviceUnavailable)
        let expected: HTTPResponse.Status = .serviceUnavailable
        func send() throws {
            throw try HTTPServerError(response: response)
        }

        let error = try #require(#expect(throws: (any Error).self) { try send() })
        let actual = (error as? any HTTPError)?.status

        #expect(actual == expected)
        #expect(throws: NotClientErrorStatus()) { try HTTPClientError(response: response) }
        #expect(throws: NotServerErrorStatus()) { try HTTPServerError(response: HTTPResponse(status: .ok)) }
    }
}
