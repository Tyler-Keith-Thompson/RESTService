// The README's examples, verbatim, so the README cannot drift from the code.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import RESTService
import RESTServiceTestSupport
import Testing

// README, Usage: from here to the end of `profile(at:token:)`.
func profile(at url: URL, token: String) async throws -> Response {
    try await Container.RESTService()
        .get(url) { request in
            var request = request
            request.headerFields[.authorization] = "Bearer \(token)"
            return request
        }
        .execute()
}

@Suite("README examples", .timeLimit(.minutes(1)))
struct READMEExamplesTests {
    @Test("Usage: a GET with a header field gives the server's response")
    func usage() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://api.example.com/me"))
            let expected = Response(body: Data(#"{"name":"Ada"}"#.utf8), httpResponse: HTTPResponse(status: .ok))
            let token: String = "secret"
            let expectedAuthorization: String = "Bearer secret"
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expected.body)))
            Container.urlSession.register { session }
            Container.RESTService.useProduction()

            let actual = try await profile(at: url, token: token)

            #expect(actual == expected)
            #expect(session.receivedRequests.first?.headerFields[.authorization] == expectedAuthorization)
        }
    }
}
