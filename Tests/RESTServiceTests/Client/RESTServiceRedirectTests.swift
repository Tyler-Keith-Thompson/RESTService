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
import Synchronization
import Testing

// The stubs redirect with every header field of the request they redirect, as
// swift-corelibs-foundation does, so a field missing from the redirected request is one the
// client removed. On Linux the stub follows the redirect inside the task, as that platform's
// HTTP protocol does, since its URLSession traps on a protocol that reports one.
@Suite("RESTService: redirects", .timeLimit(.minutes(1)))
struct RESTServiceRedirectTests {
    @Test("A redirect to another origin carries none of the configured header fields and no Cookie, Authorization or Proxy-Authorization")
    func crossOriginRedirectDropsDefaults() async throws {
        try await withTestContainer {
            let baseURL = try #require(URL(string: "https://api.example.com/v1/"))
            let url = try #require(URL(string: "users"))
            let requested = try #require(URL(string: "https://api.example.com/v1/users"))
            let location = try #require(URL(string: "https://cdn.example.net/users"))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expectedBody = Data("users".utf8)
            let expectedURLs: [URL?] = [requested, location]
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse(body: expectedBody))
            )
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
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let location = try #require(URL(string: "https://cdn.example.net/users"))
            let sessionToken = try #require(HTTPField.Name("X-Session-Token"))
            let expectedSentToken: String = "secret"
            let session = URLSession.stubbed(
                NetworkStub(requested, redirect: .found, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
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

    @Test("With no base URL, a redirect to another origin still carries none of the configured header fields")
    func crossOriginRedirectWithoutBaseDropsDefaults() async throws {
        try await withTestContainer {
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let location = try #require(URL(string: "https://cdn.example.net/users"))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let session = URLSession.stubbed(
                NetworkStub(requested, redirect: .permanentRedirect, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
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
            let baseURL = try #require(URL(string: "https://api.example.com/v1/"))
            let url = try #require(URL(string: "users"))
            let requested = try #require(URL(string: "https://api.example.com/v1/users"))
            let location = try #require(URL(string: "https://api.example.com/v2/users"))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expectedAccept: String = "application/json"
            let expectedCookie: String = "session=abc"
            let expectedAPIKey: String = "key"
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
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
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let location = try #require(URL(string: "https://api.example.com/people"))
            let expected: String = "Bearer token"
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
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
            let baseURL = try #require(URL(string: "https://api.example.com/"))
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let location = try #require(URL(string: location))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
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
            let baseURL = try #require(URL(string: "https://api.example.com/"))
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let location = try #require(URL(string: location))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expected: String = "key"
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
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
            let baseURL = try #require(URL(string: "https://api.example.com/"))
            let requested = try #require(URL(string: "https://uploads.example.net/files"))
            let location = try #require(URL(string: "https://api.example.com/files"))
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse())
            )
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
            let baseURL = try #require(URL(string: "https://api.example.com/"))
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let away = try #require(URL(string: "https://cdn.example.net/users"))
            let back = try #require(URL(string: "https://api.example.com/people"))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expectedURLs: [URL?] = [requested, away, back]
            let session = URLSession.stubbed(
                NetworkStub(requested, to: away),
                NetworkStub(away, to: back),
                NetworkStub(back, respond: StubbedResponse())
            )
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
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let location = try #require(URL(string: "https://cdn.example.net/users"))
            let expectedBody = Data(#"{"name":"Ada"}"#.utf8)
            let expectedContentType: String = "application/json"
            let expectedMethods: [HTTPRequest.Method] = [.post, .post]
            let session = URLSession.stubbed(
                NetworkStub(requested, method: .post, to: location),
                NetworkStub(location, method: .post, respond: StubbedResponse(status: .created))
            )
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

    @Test("A redirect whose target answers with an error status throws that status's error")
    func redirectTargetErrorStatusThrows() async throws {
        try await withTestContainer {
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let location = try #require(URL(string: "https://cdn.example.net/users"))
            let expected: HTTPResponse.Status = .serviceUnavailable
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, respond: StubbedResponse(status: expected))
            )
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
        try await withTestContainer {
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let location = try #require(URL(string: "https://cdn.example.net/users"))
            let expected = URLError.Code.timedOut
            let session = URLSession.stubbed(
                NetworkStub(requested, to: location),
                NetworkStub(location, fail: URLError(.timedOut))
            )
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
            #expect(error.code == expected)
        }
    }

    @Test("A session delegate's redirect policy still decides, on the request with the fields removed")
    func sessionDelegateDecidesRedirect() async throws {
        try await withTestContainer {
            let requested = try #require(URL(string: "https://api.example.com/users"))
            let location = try #require(URL(string: "https://cdn.example.net/users"))
            let apiKey = try #require(HTTPField.Name("X-Api-Key"))
            let expectedStatus: HTTPResponse.Status = .temporaryRedirect
            let expectedURLs: [URL?] = [requested]
            let delegate = RefusingRedirects()
            let session = URLSession.stubbed(
                [NetworkStub(requested, to: location), NetworkStub(location, respond: StubbedResponse())],
                delegate: delegate
            )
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
