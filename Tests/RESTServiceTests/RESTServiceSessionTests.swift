import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("RESTService: sessions", .timeLimit(.minutes(1)))
struct RESTServiceSessionTests {
    @Test("A client resolved in a nested container sends over the session registered there, and one resolved outside keeps the outer session")
    func nestedContainerSession() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let expectedOuterSent: Int = 1
            let expectedInnerSent: Int = 1
            let outerSession = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            let innerSession = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.urlSession.register { outerSession }
            Container.RESTService.useProduction()
            let outerClient = Container.RESTService()

            try await withNestedContainer {
                Container.urlSession.register { innerSession }
                let innerClient = Container.RESTService()

                _ = try await innerClient.get(url).execute()
                _ = try await outerClient.get(url).execute()
            }

            #expect(outerSession.receivedRequests.count == expectedOuterSent)
            #expect(innerSession.receivedRequests.count == expectedInnerSent)
        }
    }

    @Test("A client resolved after a nested container ends sends over the outer session")
    func sessionAfterNestedContainer() async throws {
        try await withTestContainer {
            let url = try #require(URL(string: "https://example.com/users"))
            let expectedOuterSent: Int = 1
            let expectedInnerSent: Int = 0
            let outerSession = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            let innerSession = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.urlSession.register { outerSession }
            Container.RESTService.useProduction()
            withNestedContainer {
                Container.urlSession.register { innerSession }
            }
            let sut = Container.RESTService()

            _ = try await sut.get(url).execute()

            #expect(outerSession.receivedRequests.count == expectedOuterSent)
            #expect(innerSession.receivedRequests.count == expectedInnerSent)
        }
    }
}
