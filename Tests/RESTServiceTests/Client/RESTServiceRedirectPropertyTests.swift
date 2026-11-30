// A property test against a naive reference: a redirect keeps the fields the client sent when the
// URL redirected and the redirect's target have the same origin, as a string of the scheme, the
// lowercased host and the port (the scheme's default when none is written) models it, and loses
// them otherwise.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
import Testing

@Suite("RESTService: redirect properties", .timeLimit(.minutes(1)))
struct RESTServiceRedirectPropertyTests {
    @Test("A redirect keeps the fields the client sent exactly when its target has the origin of the URL redirected, whatever the two are", .tags(.randomized))
    func redirectKeepsFieldsWithinTheOrigin() async throws {
        let schemes: [String] = ["http", "https"]
        let hosts: [String] = ["api.example.com", "API.Example.COM", "cdn.example.net"]
        let ports: [Int?] = [nil, 80, 443, 8443]
        let component = Gen.int(in: 0 ... 2).array(of: 3)
        let apiKey = try #require(HTTPField.Name("X-Api-Key"))
        let sessionToken = try #require(HTTPField.Name("X-Session-Token"))
        func url(_ component: [Int], path: String) throws -> URL {
            let port = ports[component[2] % ports.count].map { ":\($0)" } ?? ""
            return try #require(URL(string: "\(schemes[component[0] % schemes.count])://\(hosts[component[1]])\(port)\(path)"))
        }
        func naiveOrigin(_ component: [Int]) -> String {
            let scheme = schemes[component[0] % schemes.count]
            let port = ports[component[2] % ports.count] ?? (scheme == "https" ? 443 : 80)
            return "\(scheme)://\(hosts[component[1]].lowercased()):\(port)"
        }
        await withTestContainer {
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: component, component) { from, to in
                let requested = try url(from, path: "/users")
                let location = try url(to, path: "/people")
                let expected: String? = naiveOrigin(from) == naiveOrigin(to) ? "kept" : nil
                let session = URLSession.stubbed(
                    NetworkStub(requested, to: location),
                    NetworkStub(location, respond: StubbedResponse())
                )
                let configuration = RESTServiceConfiguration(headerFields: [apiKey: "kept", .authorization: "kept"], session: session)
                let sut = Container.RESTService(configuration)

                _ = try await sut.get(requested) { request in
                    var request = request
                    request.headerFields[sessionToken] = "kept"
                    return request
                }.execute()

                let actual = try #require(session.receivedRequests.last)
                #expect(actual.url == location)
                #expect(actual.headerFields[apiKey] == expected)
                #expect(actual.headerFields[.authorization] == expected)
                #expect(actual.headerFields[sessionToken] == expected)
            }
        }
    }
}
