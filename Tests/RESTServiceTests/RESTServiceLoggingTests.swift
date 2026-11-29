// The one test that reads logs, as cancellation's rule is about them: it is not a failure, so it
// is never logged as one. Its path is used by no other test, so the records it reads are its own.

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
}
