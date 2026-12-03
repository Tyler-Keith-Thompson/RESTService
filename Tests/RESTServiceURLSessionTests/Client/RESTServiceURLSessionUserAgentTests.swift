// The User-Agent the production client sends over a URLSession (RFC 9110 §10.1.5), read from the
// request the session's URLProtocol stub receives: RESTService by default, the configuration's
// userAgent, the request modifier's, and none from the client with a userAgent of nil. The stub
// sees the request as the client sends it, so the User-Agent a session adds to a request without
// one isn't here.

import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("RESTServiceURLSession: User-Agent", .timeLimit(.minutes(1)))
struct RESTServiceURLSessionUserAgentTests {
    @Test("A request over a URLSession carries User-Agent: RESTService by default")
    func defaultUserAgentIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expected: [String] = ["RESTService"]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            _ = try await sut.get(url).execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[values: .userAgent] == expected)
        }
    }

    @Test("A configuration's userAgent is sent over a URLSession in place of the library's")
    func configuredUserAgentIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let userAgent = try UserAgent(Product(name: "Weather", version: "2.4"), [.comment("iOS 18.1")])
            let expected: [String] = ["Weather/2.4 (iOS 18.1)"]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(userAgent: userAgent, session: session))

            _ = try await sut.get(url).execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[values: .userAgent] == expected)
        }
    }

    @Test("A User-Agent the request modifier sets is sent over a URLSession in place of the configuration's")
    func modifierUserAgentIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let userAgent = try UserAgent(Product(name: "Weather", version: "2.4"))
            let expected: [String] = ["Weather/2.4"]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            _ = try await sut.get(url) {
                var request = $0
                request.headerFields.setValue(userAgent)
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[values: .userAgent] == expected)
        }
    }

    @Test("With no userAgent, the client hands a URLSession a request with no User-Agent")
    func noUserAgentSendsNone() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expected: [String] = []
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(userAgent: nil, session: session))

            _ = try await sut.get(url).execute()

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[values: .userAgent] == expected)
        }
    }
}
