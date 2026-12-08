import Afluent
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
import Synchronization
import Testing
import URLMacro

// The stubs redirect with every header field of the request they redirect, as
// swift-corelibs-foundation does, so a field missing from the redirected request is one the
// client removed. On Linux the stub follows the redirect inside the task, as that platform's
// HTTP protocol does, since its URLSession traps on a protocol that reports one.
@Suite("RESTService: redirects", .timeLimit(.minutes(1)))
struct RESTServiceRedirectTests {
    @Test("A redirect to another origin carries none of the configured header fields and no Cookie, Authorization or Proxy-Authorization")
    func crossOriginRedirectDropsDefaults() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("users")
            let requested = #URL("https://api.example.com/v1/users")
            let location = #URL("https://cdn.example.net/users")
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expectedBody = Data("users".utf8)
            let expectedURLs: [URL?] = [requested, location]
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse(body: expectedBody))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(
                baseURL: baseURL,
                headerFields: [
                    .accept: "application/json",
                    .authorization: "Bearer token",
                    .proxyAuthorization: "Basic cHJveHk6c2VjcmV0",
                    .cookie: "session=abc",
                    apiKey: "key",
                ],
                session: session
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let output = try await sut.get(url).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(session.receivedRequests.map(\.url) == expectedURLs)
            #expect(actual.headerFields[.accept] == nil)
            #expect(actual.headerFields[.authorization] == nil)
            #expect(actual.headerFields[.proxyAuthorization] == nil)
            #expect(actual.headerFields[.cookie] == nil)
            #expect(actual.headerFields[apiKey] == nil)
            #expect(output.data == expectedBody)
        }
    }

    @Test("A redirect to another origin carries none of the fields the request modifier set")
    func crossOriginRedirectDropsModifierFields() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://cdn.example.net/users")
            let sessionToken = try #require(HTTPField.Name("X-Session-Token"))
            let expectedSentToken: String = "secret"
            let session = URLSession.stubbed(
                NetworkStub(requested, redirect: .found, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested) { request in
                var request = request
                request.headerFields[sessionToken] = expectedSentToken
                request.headerFields[.authorization] = "Bearer token"
                return request
            }.execute()

            let sent = try #require(session.receivedRequests.first)
            let actual = try #require(session.receivedRequests.last)
            #expect(sent.headerFields[sessionToken] == expectedSentToken)
            #expect(actual.headerFields[sessionToken] == nil)
            #expect(actual.headerFields[.authorization] == nil)
        }
    }

    @Test("A redirect to another origin keeps the configuration's User-Agent while it drops the configured Authorization and Cookie (RFC 9110 §10.1.5, §15.4)")
    func crossOriginRedirectKeepsConfiguredUserAgent() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("users")
            let requested = #URL("https://api.example.com/v1/users")
            let location = #URL("https://cdn.example.net/users")
            let userAgent = try UserAgent(Product(name: "Weather", version: "2.4"), [.comment("iOS 18.1")])
            let expectedURLs: [URL?] = [requested, location]
            let expectedUserAgents: [[String]] = [["Weather/2.4 (iOS 18.1)"], ["Weather/2.4 (iOS 18.1)"]]
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(
                baseURL: baseURL,
                headerFields: [.authorization: "Bearer token", .cookie: "session=abc"],
                userAgent: userAgent,
                session: session
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(session.receivedRequests.map(\.url) == expectedURLs)
            #expect(session.receivedRequests.map { $0.headerFields[values: .userAgent] } == expectedUserAgents)
            #expect(actual.headerFields[.authorization] == nil)
            #expect(actual.headerFields[.cookie] == nil)
        }
    }

    @Test("A redirect to another origin keeps the User-Agent the request modifier set while it drops the modifier's other fields (RFC 9110 §10.1.5, §15.4)")
    func crossOriginRedirectKeepsModifierUserAgent() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://cdn.example.net/users")
            let sessionToken = try #require(HTTPField.Name("X-Session-Token"))
            let userAgent = try UserAgent(Product(name: "Weather", version: "2.4"))
            let expectedUserAgent: [String] = ["Weather/2.4"]
            let session = URLSession.stubbed(
                NetworkStub(requested, redirect: .found, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested) { request in
                var request = request
                request.headerFields.setValue(userAgent)
                request.headerFields[sessionToken] = "secret"
                request.headerFields[.authorization] = "Bearer token"
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.url == location)
            #expect(actual.headerFields[values: .userAgent] == expectedUserAgent)
            #expect(actual.headerFields[sessionToken] == nil)
            #expect(actual.headerFields[.authorization] == nil)
        }
    }

    @Test("With no base URL, a redirect to another origin still carries none of the configured header fields")
    func crossOriginRedirectWithoutBaseDropsDefaults() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://cdn.example.net/users")
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let session = URLSession.stubbed(
                NetworkStub(requested, redirect: .permanentRedirect, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [apiKey: "key", .cookie: "session=abc"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.headerFields[apiKey] == nil)
            #expect(actual.headerFields[.cookie] == nil)
        }
    }

    @Test("A redirect within the base URL's origin keeps the configured header fields")
    func sameOriginRedirectKeepsDefaults() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("users")
            let requested = #URL("https://api.example.com/v1/users")
            let location = #URL("https://api.example.com/v2/users")
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expectedAccept: String = "application/json"
            let expectedCookie: String = "session=abc"
            let expectedAPIKey: String = "key"
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(
                baseURL: baseURL,
                headerFields: [.accept: expectedAccept, .cookie: expectedCookie, apiKey: expectedAPIKey],
                session: session
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(url).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.url == location)
            #expect(actual.headerFields[.accept] == expectedAccept)
            #expect(actual.headerFields[.cookie] == expectedCookie)
            #expect(actual.headerFields[apiKey] == expectedAPIKey)
        }
    }

    @Test("A redirect within the origin keeps the Authorization a stub hands on, as the client removes none")
    func sameOriginRedirectKeepsAuthorization() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://api.example.com/people")
            let expected: String = "Bearer token"
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [.authorization: expected], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.headerFields[.authorization] == expected)
        }
    }

    @Test("A redirect to another port, scheme or host is to another origin", arguments: [
        "https://api.example.com:8443/users",
        "http://api.example.com/users",
        "https://www.api.example.com/users",
    ])
    func otherPortOrSchemeIsAnotherOrigin(location: String) async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/")
            let requested = #URL("https://api.example.com/users")
            let location = try #require(URL(string: location))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [apiKey: "key"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.url == location)
            #expect(actual.headerFields[apiKey] == nil)
        }
    }

    @Test("A redirect that writes out the default port, or the host in capitals, stays within the origin", arguments: [
        "https://api.example.com:443/people",
        "https://API.Example.com/people",
    ])
    func defaultPortIsTheSameOrigin(location: String) async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/")
            let requested = #URL("https://api.example.com/users")
            let location = try #require(URL(string: location))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expected: String = "key"
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [apiKey: expected], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.headerFields[apiKey] == expected)
        }
    }

    // RFC 6454 §4: "Let uri-scheme be the scheme component of the URI, converted to lowercase."
    // RFC 3986 §6.2.2.2: URIs that percent-encode unreserved characters "should be normalized by
    // decoding any percent-encoded octet that corresponds to an unreserved character", and
    // §6.2.2.1: "the hexadecimal digits within a percent-encoding triplet (e.g., "%3a" versus
    // "%3A") are case-insensitive". §6.2.3: "an explicit ":port", for which the port is empty or
    // the default for the scheme, is equivalent to one where the port and its ":" delimiter are
    // elided".
    @Test("A redirect whose scheme is in capitals, whose host percent-encodes unreserved characters, or whose port is empty stays within the origin", arguments: [
        "HTTPS://api.example.com/people",
        "https://%61pi.example.com/people",
        "https://api.exa%6dple.com/people",
        "https://api.exa%6Dple.com/people",
        "https://api.example.com:/people",
    ])
    func equivalentSpellingIsTheSameOrigin(location: String) async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/")
            let requested = #URL("https://api.example.com/users")
            let location = try #require(URL(string: location))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expected: String = "key"
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [apiKey: expected], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.headerFields[apiKey] == expected)
        }
    }

    @Test("A request to another server loses the modifier's credentials when redirected to the base URL's origin")
    func redirectFromAnotherServerToTheBaseDropsFields() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/")
            let requested = #URL("https://uploads.example.net/files")
            let location = #URL("https://api.example.com/files")
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [.accept: "application/json"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested) { request in
                var request = request
                request.headerFields[.authorization] = "Bearer uploads-token"
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.headerFields[.authorization] == nil)
        }
    }

    @Test("Fields a redirect to another origin removed don't come back when a second redirect returns to the base URL's origin")
    func removedFieldsStayRemoved() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/")
            let requested = #URL("https://api.example.com/users")
            let away = #URL("https://cdn.example.net/users")
            let back = #URL("https://api.example.com/people")
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expectedURLs: [URL?] = [requested, away, back]
            let session = URLSession.stubbed(
                NetworkStub(requested, to: away),
                NetworkStub(away, to: back),
                NetworkStub(back, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(baseURL: baseURL, headerFields: [apiKey: "key"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(session.receivedRequests.map(\.url) == expectedURLs)
            #expect(actual.headerFields[apiKey] == nil)
        }
    }

    @Test("A 307 to another origin resends the body with its Content-Type")
    func crossOriginRedirectKeepsContentFields() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://cdn.example.net/users")
            let expectedBody = Data(#"{"name":"Ada"}"#.utf8)
            let expectedContentType: String = "application/json"
            let expectedMethods: [HTTPRequest.Method] = [.post, .post]
            let session = URLSession.stubbed(
                NetworkStub(requested, method: .post, to: location),
                NetworkStub(location, method: .post, respond: StubbedResponse(status: .created))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [.authorization: "Bearer token"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.post(requested, body: expectedBody) { request in
                var request = request
                request.headerFields[.contentType] = expectedContentType
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies.last == expectedBody)
            #expect(actual.headerFields[.contentType] == expectedContentType)
            #expect(actual.headerFields[.authorization] == nil)
        }
    }

    @Test("A 301, 302 or 303 that turns a POST into a GET sends no content-specific field and no body", arguments: [
        HTTPResponse.Status.movedPermanently,
        .found,
        .seeOther,
    ])
    func methodChangedToGETDropsContentFields(status: HTTPResponse.Status) async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://api.example.com/users/1")
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let digest = try #require(HTTPField.Name("Digest"))
            let body = Data(#"{"name":"Ada"}"#.utf8)
            let expectedAPIKey: String = "key"
            let expectedMethods: [HTTPRequest.Method] = [.post, .get]
            let expectedBody = Data()
            let session = URLSession.stubbed(
                NetworkStub(requested, method: .post, redirect: status, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [apiKey: expectedAPIKey], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.post(requested, body: body) { request in
                var request = request
                request.headerFields[.contentType] = "application/json"
                request.headerFields[.contentEncoding] = "identity"
                request.headerFields[.contentLanguage] = "en"
                request.headerFields[.contentLocation] = "/users/new"
                request.headerFields[.contentLength] = "\(body.count)"
                request.headerFields[digest] = "sha-256=X48E9qOokqqrvdts8nOJRJN3OWDUoyWxBf7kbu9DBPE="
                request.headerFields[.lastModified] = "Tue, 15 Nov 1994 12:45:26 GMT"
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies.last == expectedBody)
            #expect(actual.headerFields[.contentType] == nil)
            #expect(actual.headerFields[.contentEncoding] == nil)
            #expect(actual.headerFields[.contentLanguage] == nil)
            #expect(actual.headerFields[.contentLocation] == nil)
            #expect(actual.headerFields[.contentLength] == nil)
            #expect(actual.headerFields[digest] == nil)
            #expect(actual.headerFields[.lastModified] == nil)
            #expect(actual.headerFields[apiKey] == expectedAPIKey)
        }
    }

    @Test("A 308 within the origin resends the body with its content-specific fields")
    func methodKeptKeepsContentFields() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://api.example.com/people")
            let expectedBody = Data(#"{"name":"Ada"}"#.utf8)
            let expectedContentType: String = "application/json"
            let expectedContentLanguage: String = "en"
            let expectedMethods: [HTTPRequest.Method] = [.put, .put]
            let session = URLSession.stubbed(
                NetworkStub(requested, method: .put, redirect: .permanentRedirect, to: location),
                NetworkStub(location, method: .put, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.put(requested, body: expectedBody) { request in
                var request = request
                request.headerFields[.contentType] = expectedContentType
                request.headerFields[.contentLanguage] = expectedContentLanguage
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(session.receivedBodies.last == expectedBody)
            #expect(actual.headerFields[.contentType] == expectedContentType)
            #expect(actual.headerFields[.contentLanguage] == expectedContentLanguage)
        }
    }

    @Test("A redirect within the origin sends the request's own Cookie, not the cookies the session stores for its URL")
    func sameOriginRedirectKeepsTheRequestsCookie() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://api.example.com/people")
            let expected: String = "session=explicit"
            let stored = try #require(HTTPCookie(properties: [.domain: "api.example.com", .path: "/", .name: "stored", .value: "1"]))
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
            let cookieStorage = try #require(session.configuration.httpCookieStorage)
            cookieStorage.setCookie(stored)
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [.cookie: expected], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.url == location)
            #expect(actual.headerFields[.cookie] == expected)
        }
    }

    @Test("The request's own Cookie isn't sent again when a redirect returns to its origin after leaving it")
    func cookieStaysRemovedAfterLeavingTheOrigin() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let away = #URL("https://cdn.example.net/users")
            let back = #URL("https://api.example.com/people")
            let again = #URL("https://api.example.com/people/1")
            let expectedURLs: [URL?] = [requested, away, back, again]
            let expectedCookies: [String?] = [nil, nil, nil]
            let session = URLSession.stubbed(
                NetworkStub(requested, to: away),
                NetworkStub(away, to: back),
                NetworkStub(back, to: again),
                NetworkStub(again, respond: StubbedResponse())
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [.cookie: "session=explicit"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.get(requested).execute()

            let actual = session.receivedRequests.dropFirst().map { $0.headerFields[.cookie] }
            #expect(session.receivedRequests.map(\.url) == expectedURLs)
            #expect(actual == expectedCookies)
        }
    }

    // Repeated within the test because a stub that let URLSession finish at the 3xx did so only
    // sometimes; each round sends with a session of its own, so its requests are counted alone.
    @Test("A followed redirect sends exactly two requests and answers with the target's response, every time")
    func followedRedirectSendsTwoRequests() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://api.example.com/people")
            let expectedURLs: [URL?] = [requested, location]
            let expectedStatus: HTTPResponse.Status = .ok
            let expectedBody = Data("people".utf8)
            let rounds = 50
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }

            for _ in 0..<rounds {
                let session = URLSession.stubbed(
                    NetworkStub(requested, to: location),
                    NetworkStub(location, respond: StubbedResponse(status: expectedStatus, body: expectedBody))
                )
                Container.RESTServiceURLSessionTransport.useProduction()
                let sut = Container.RESTService(RESTServiceConfiguration(session: session))

                let actual = try await sut.get(requested).execute()

                #expect(session.receivedRequests.map(\.url) == expectedURLs)
                #expect(actual.response.status == expectedStatus)
                #expect(actual.data == expectedBody)
            }
        }
    }

    @Test("A redirect whose target answers with an error status throws that status's error")
    func redirectTargetErrorStatusThrows() async throws {
        await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://cdn.example.net/users")
            let expected: HTTPResponse.Status = .serviceUnavailable
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse(status: expected))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = await #expect(throws: HTTPServerError.self) {
                try await sut.get(requested).execute()
            }

            #expect(actual?.status == expected)
        }
    }

    @Test("A redirect whose target fails to load throws transportFailed")
    func redirectTargetTransportFailureThrows() async throws {
        await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://cdn.example.net/users")
            let expected = TransportFailure.timedOut
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, fail: URLError(.timedOut))
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = await #expect(throws: RESTServiceError.self) {
                try await sut.get(requested).execute()
            }

            guard case .transportFailed(let error, _) = actual else {
                Issue.record("Expected transportFailed, got \(String(describing: actual))")
                return
            }
            #expect(error == expected)
        }
    }

    // RFC 9110 §15.4: "A client SHOULD detect and intervene in cyclical redirections (i.e.,
    // "infinite" redirection loops)." URLSession does it by a limit, not by spotting a URL seen
    // before: Apple's URLSession, given the redirects a protocol reports (observed on macOS 27),
    // and swift-corelibs-foundation 6.4.3's HTTP protocol (HTTPURLProtocol.swift:458-470, a limit
    // that "mirrors Darwin", which the stub follows on Linux) both fail a task that would follow
    // its 21st redirect with URLError(.httpTooManyRedirects), so a cycle of any length ends after
    // 21 requests. The limit holds with the client's RedirectDelegate deciding each redirect, as
    // it does for the streamed path too. The transport reads the error as
    // TransportFailure.other.
    @Test("A redirect cycle ends after 21 requests with transportFailed(.other), buffered or streamed (RFC 9110 §15.4)", arguments: [
        [#URL("https://api.example.com/a"), #URL("https://api.example.com/b")],
        [#URL("https://api.example.com/a"), #URL("https://api.example.com/b"), #URL("https://api.example.com/c")],
    ], [false, true])
    func redirectCycleEnds(cycle: [URL], streamed: Bool) async throws {
        try await withTestContainer {
            let expected = TransportFailure.other
            let expectedRequestCount: Int = 21
            let session = URLSession.stubbed(cycle.indices.map { index in
                NetworkStub(cycle[index], redirect: .found, to: cycle[(index + 1) % cycle.count])
            })
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))
            let requested = try #require(cycle.first)

            func send() async throws {
                if streamed {
                    _ = try await sut.streamRequest(requested) { $0.response.status }.execute()
                } else {
                    _ = try await sut.get(requested).execute()
                }
            }
            let actual = await #expect(throws: RESTServiceError.self) { try await send() }

            let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = actual { failure } else { nil }
            #expect(actualFailure == expected)
            #expect(session.receivedRequests.count == expectedRequestCount)
        }
    }

    @Test("A session delegate's redirect policy still decides, on the request with the fields removed")
    func sessionDelegateDecidesRedirect() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://cdn.example.net/users")
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expectedStatus: HTTPResponse.Status = .temporaryRedirect
            let expectedURLs: [URL?] = [requested]
            let delegate = RefusingRedirects()
            let session = URLSession.stubbed(
                [NetworkStub(requested, to: location), NetworkStub(location, respond: StubbedResponse())],
                delegate: delegate
            )
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(headerFields: [apiKey: "key"], session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            let actual = try await sut.get(requested).execute()

            let offered = try #require(delegate.offered.withLock { $0 })
            #expect(actual.response.status == expectedStatus)
            #expect(session.receivedRequests.map(\.url) == expectedURLs)
            #expect(offered.url == location)
            #expect(offered.value(forHTTPHeaderField: apiKey.rawName) == nil)
        }
    }
}

/// A session delegate that refuses every redirect and keeps the request it was offered.
private final class RefusingRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    let offered = Mutex<URLRequest?>(nil)

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        offered.withLock { $0 = request }
        completionHandler(nil)
    }
}
