// The tests that read logs, as their rules are about them: cancellation is not a failure, so it
// is never logged as one, and credentials are never logged at all. Each uses a host no other test
// does, so the records it reads are its own.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("RESTService: logging", .timeLimit(.minutes(1)))
struct RESTServiceLoggingTests {
    @Test("Cancelling work in flight throws CancellationError and logs no error, only debug records")
    func cancellationIsNotLoggedAsAnError() async throws {
        try await withTestContainer {
            let host: String = "cancelled-in-flight.logging.example.com"
            let url = try #require(URL(string: "https://\(host)/users"))
            let expectedMessages: [String] = ["Sending request", "Request cancelled"]
            let expectedLevels: [Logger.Level] = [.debug, .debug]
            let gate = ResponseGate()
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(), heldBy: gate))
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            let sut = Container.RESTService(configuration)
            let execution = Task { try await sut.get(url).execute() }
            try await gate.requestReceived()

            execution.cancel()

            func awaitExecution() async throws {
                _ = try await execution.value
            }
            await #expect(throws: CancellationError.self) { try await awaitExecution() }
            let actual = RecordedLogs.records(where: "host", is: host)
            #expect(actual.map(\.message) == expectedMessages)
            #expect(actual.map(\.level) == expectedLevels)
        }
    }

    @Test("A request's Authorization value, and the 401 answering it, are never logged")
    func credentialsAreNotLogged() async throws {
        try await withTestContainer {
            let host: String = "credentials.logging.example.com"
            let url = try #require(URL(string: "https://\(host)/me"))
            let token: String = "logged-token-must-not-appear"
            let challenge: String = #"Bearer realm="logging", error="invalid_token""#
            let stubbed = StubbedResponse(status: .unauthorized, headerFields: [.wwwAuthenticate: challenge])
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url) {
                    var request = $0
                    request.headerFields.setValue(Authorization(try .bearer(token)))
                    return request
                }.execute()
            }
            await #expect(throws: HTTPClientError.unauthorized) { try await get() }

            let actual = RecordedLogs.records(where: "host", is: host)
            #expect(!actual.isEmpty)
            #expect(actual.allSatisfy { record in !"\(record.message) \(record.metadata)".contains(token) })
        }
    }
}
