// A property test against a naive reference: a redirect keeps the fields the client sent when the
// URL redirected and the redirect's target have the same origin, as a string of the scheme, the
// lowercased host and the port (the scheme's default when none is written) models it, and loses
// them otherwise, but for the User-Agent, which every redirect keeps; and it loses the content-specific fields exactly when it changes the method to
// GET, as a table of the statuses that change it models.
// propertyCheck draws only each case's seed, with the generator's raw next(); the case's values
// come from a SwiftPRNG generator with that seed through its platform-stable draws, so a failure's
// reported input is a seed that reproduces it on every platform and Swift release, with `seeds`
// set to `Gen<UInt64>.always(<seed>)`.

import Afluent
import DependencyInjection
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Generators
import HTTPTypes
import Logging
import PropertyBased
import RESTService
import RESTServiceTestSupport
import RESTServiceURLSession
import Sampling
import Testing
import URLMacro

@Suite("RESTService: redirect properties", .timeLimit(.minutes(1)))
struct RESTServiceRedirectPropertyTests {
    @Test("A redirect keeps the fields the client sent exactly when its target has the origin of the URL redirected, whatever the two are, and the User-Agent always", .tags(.randomized))
    func redirectKeepsFieldsWithinTheOrigin() async throws {
        let schemes: [String] = ["http", "https"]
        let hosts: [String] = ["api.example.com", "API.Example.COM", "cdn.example.net"]
        let ports: [Int?] = [nil, 80, 443, 8443]
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        let apiKey = try #require(HTTPField.Name("X-Api-Key"))
        let sessionToken = try #require(HTTPField.Name("X-Session-Token"))
        let expectedUserAgent: [String] = ["RESTService"]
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

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let from = (0 ..< 3).map { _ in generator.integer(in: 0 ... 2) }
                let to = (0 ..< 3).map { _ in generator.integer(in: 0 ... 2) }
                let requested = try url(from, path: "/users")
                let location = try url(to, path: "/people")
                let expected: String? = naiveOrigin(from) == naiveOrigin(to) ? "kept" : nil
                let session = URLSession.stubbed(
                    NetworkStub(requested, to: location),
                    NetworkStub(location, respond: StubbedResponse())
                )
                Container.RESTServiceURLSessionTransport.useProduction()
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
                #expect(actual.headerFields[values: .userAgent] == expectedUserAgent)
            }
        }
    }

    // The naive reference: a 303 turns any method but HEAD into GET, a 301 or 302 turns a POST into
    // one, and any other redirect keeps the method; the content-specific fields go exactly when
    // that made a GET of a method other than GET or HEAD (RFC 9110 §15.4 step 5).
    @Test("A redirect drops the content-specific fields exactly when it turns another method into GET, whatever the method and redirect status", .tags(.randomized))
    func redirectDropsContentFieldsExactlyOnAChangeToGET() async throws {
        let methods: [HTTPRequest.Method] = [.get, .head, .post, .put, .patch, .delete, .options]
        let statuses: [HTTPResponse.Status] = [.movedPermanently, .found, .seeOther, .temporaryRedirect, .permanentRedirect]
        let digest = try #require(HTTPField.Name("Digest"))
        func naiveMethod(after status: HTTPResponse.Status, from method: HTTPRequest.Method) -> HTTPRequest.Method {
            let makesGET = status == .seeOther && method != .head || [.movedPermanently, .found].contains(status) && method == .post
            return makesGET ? .get : method
        }
        let seeds = Generator<UInt64, Shrink.None<UInt64>>(run: { $0.next() }, shrink: { _ in Shrink.None() })
        await withTestContainer {
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            await propertyCheck(count: 100, input: seeds) { seed in
                var generator = Xoshiro256StarStar(seed: seed)
                let method = methods[generator.integer(in: 0 ..< methods.count)]
                let status = statuses[generator.integer(in: 0 ..< statuses.count)]
                let requested = #URL("https://api.example.com/users")
                let location = #URL("https://api.example.com/people")
                let redirectedMethod = naiveMethod(after: status, from: method)
                let changedToGET = redirectedMethod != method && method != .get && method != .head
                let expectedContentType: String? = changedToGET ? nil : "application/json"
                let expectedContentLanguage: String? = changedToGET ? nil : "en"
                let expectedDigest: String? = changedToGET ? nil : "sha-256=AAAA"
                let expectedMethods: [HTTPRequest.Method] = [method, redirectedMethod]
                let session = URLSession.stubbed(
                    NetworkStub(requested, method: method, redirect: status, to: location),
                    NetworkStub(location, method: redirectedMethod, respond: StubbedResponse())
                )
                Container.RESTServiceURLSessionTransport.useProduction()
                let sut = Container.RESTService(RESTServiceConfiguration(session: session))

                _ = try await sut.request(requested, method: method, body: nil) { request in
                    var request = request
                    request.headerFields[.contentType] = "application/json"
                    request.headerFields[.contentLanguage] = "en"
                    request.headerFields[digest] = "sha-256=AAAA"
                    return request
                }.execute()

                let actual = try #require(session.receivedRequests.last)
                #expect(session.receivedRequests.map(\.method) == expectedMethods)
                #expect(actual.headerFields[.contentType] == expectedContentType)
                #expect(actual.headerFields[.contentLanguage] == expectedContentLanguage)
                #expect(actual.headerFields[digest] == expectedDigest)
            }
        }
    }
}
