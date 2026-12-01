import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import Testing
import URLMacro

extension Container {
    // The session the consumers below configure their clients with, so each test registers a stub
    // where a consumer's configuration reads it.
    fileprivate static let injectionTestSession = Factory { URLSession.shared }
}

/// A consumer that injects its client once, when it is made, with a configuration of its own.
private struct ConstructorInjectedConsumer {
    static let baseURL = #URL("https://api.example.com/v1/")

    @ConstructorInjected(
        Container.RESTService,
        RESTServiceConfiguration(baseURL: Self.baseURL, headerFields: [.accept: "application/json"], transport: Container.RESTServiceURLSessionTransport(Container.injectionTestSession()))
    )
    var restService: any RESTService
}

/// A consumer that injects its client on its first read, with a configuration of its own.
private final class LazyInjectedConsumer {
    static let baseURL = #URL("https://api.example.com/v2/")

    @LazyInjected(
        Container.RESTService,
        RESTServiceConfiguration(baseURL: LazyInjectedConsumer.baseURL, headerFields: [.accept: "text/plain"], transport: Container.RESTServiceURLSessionTransport(Container.injectionTestSession()))
    )
    var restService: any RESTService
}

@Suite("RESTService: injected through a macro with a configuration", .timeLimit(.minutes(1)))
struct RESTServiceInjectionTests {
    @Test("A client injected with @ConstructorInjected and a configuration sends over its session, to a URL resolved against its base URL, with its default fields")
    func constructorInjectedClientUsesConfiguration() async throws {
        try await withTestContainer {
            let url = #URL("users")
            let expected = #URL("https://api.example.com/v1/users")
            let expectedURLs: [String] = [expected.absoluteString]
            let expectedAccept: String = "application/json"
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.injectionTestSession.register { session }
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = ConstructorInjectedConsumer()

            _ = try await sut.restService.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
            #expect(session.receivedRequests.first?.headerFields[.accept] == expectedAccept)
        }
    }

    @Test("A client injected with @LazyInjected and a configuration sends over its session, to a URL resolved against its base URL, with its default fields")
    func lazyInjectedClientUsesConfiguration() async throws {
        try await withTestContainer {
            let url = #URL("greeting")
            let expected = #URL("https://api.example.com/v2/greeting")
            let expectedURLs: [String] = [expected.absoluteString]
            let expectedAccept: String = "text/plain"
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.injectionTestSession.register { session }
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = LazyInjectedConsumer()

            _ = try await sut.restService.get(url).execute()

            let actual: [String] = session.receivedRequests.map { "\($0.scheme ?? "")://\($0.authority ?? "")\($0.path ?? "")" }
            #expect(actual == expectedURLs)
            #expect(session.receivedRequests.first?.headerFields[.accept] == expectedAccept)
        }
    }
}
