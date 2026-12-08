import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Testing
import URLMacro

@Suite("WWWAuthenticate and ProxyAuthenticate, read from the errors the client throws", .timeLimit(.minutes(1)))
struct WWWAuthenticateTests {
    @Test("A 401's WWW-Authenticate with two challenges parses into both, read from the thrown HTTPClientError")
    func unauthorizedCarriesChallenges() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/me")
            let fieldValue: String = #"Basic realm="a", Bearer realm="b", error="invalid_token""#
            let expected = try [
                Challenge(scheme: "Basic", parameters: [AuthenticationParameter(name: "realm", value: "a")]),
                Challenge(scheme: "Bearer", parameters: [
                    AuthenticationParameter(name: "realm", value: "b"),
                    AuthenticationParameter(name: "error", value: "invalid_token"),
                ]),
            ]
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(status: .unauthorized, headerFields: [.wwwAuthenticate: fieldValue])))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.unauthorized) { try await get() }

            let actual = try #require(try error?.response?.headerFields.value(WWWAuthenticate.self))
            #expect(actual.challenges == expected)
            #expect(actual.challenges.map(\.realm) == ["a", "b"])
            #expect(actual.challenges.last?[parameter: "error"] == "invalid_token")
        }
    }

    @Test("A 407's Proxy-Authenticate parses into its challenges, read from the thrown HTTPClientError")
    func proxyAuthenticationRequiredCarriesChallenges() async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/me")
            let expected = try [Challenge(scheme: "Basic", parameters: [
                AuthenticationParameter(name: "realm", value: "proxy"),
                AuthenticationParameter(name: "charset", value: "UTF-8"),
            ])]
            let stubbed = StubbedResponse(status: .proxyAuthenticationRequired, headerFields: [.proxyAuthenticate: #"Basic realm="proxy", charset="UTF-8""#])
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            func get() async throws {
                _ = try await sut.get(url).execute()
            }
            let error = await #expect(throws: HTTPClientError.proxyAuthenticationRequired) { try await get() }

            let actual = try #require(try error?.response?.headerFields.value(ProxyAuthenticate.self))
            #expect(actual.challenges == expected)
        }
    }
}
