// The README's examples, verbatim, so the README cannot drift from the code.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

// README, Usage: from here to the end of `profile(at:token:configuration:)`.
func profile(at url: URL, token: String, configuration: RESTServiceConfiguration) async throws -> Data {
    let output = try await Container.RESTService(configuration)
        .get(url) {
            var request = $0
            request.headerFields.setValue(Authorization(try .bearer(token)))
            return request
        }
        .execute()
    return output.data
}

@Suite("README examples", .timeLimit(.minutes(1)))
struct READMEExamplesTests {
    @Test("Usage: a GET with a header field gives the server's body")
    func usage() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/me")
            let expected = Data(#"{"name":"Ada"}"#.utf8)
            let token: String = "secret"
            let expectedAuthorization: String = "Bearer secret"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expected)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            let actual = try await profile(at: url, token: token, configuration: configuration)

            #expect(actual == expected)
            #expect(session.receivedRequests.first?.headerFields[.authorization] == expectedAuthorization)
        }
    }
}
