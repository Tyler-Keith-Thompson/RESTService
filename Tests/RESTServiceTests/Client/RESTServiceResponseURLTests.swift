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
import Testing
import URLMacro

// RFC 3986 §5.1.3: the URI of the last request in a redirect chain is the base URI of the
// response, so the output and the error statuses carry it.
@Suite("RESTService: the URL a response came from", .timeLimit(.minutes(1)))
struct RESTServiceResponseURLTests {
    @Test("After a 307 to another path, the response's url is the redirect's target")
    func redirectedResponseCarriesTarget() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/v1/users")
            let expected = #URL("https://api.example.com/v2/users")
            let session = URLSession.stubbed(
                NetworkStub(requested, redirect: .temporaryRedirect, to: expected),
                NetworkStub(expected, respond: StubbedResponse(body: Data("users".utf8)))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.get(requested).execute().url

            #expect(actual == expected)
        }
    }

    @Test("With no redirect, the response's url is the URL the request was sent to, resolved against the base URL")
    func unredirectedResponseCarriesRequestURL() async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = #URL("users?page=2")
            let expected = #URL("https://api.example.com/v1/users?page=2")
            let session = URLSession.stubbed(NetworkStub(expected, respond: StubbedResponse()))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.get(url).execute().url

            #expect(actual == expected)
        }
    }

    @Test("A 4xx after a redirect throws an HTTPClientError carrying the redirect's target")
    func clientErrorAfterRedirectCarriesTarget() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/v1/users/7")
            let expected = #URL("https://api.example.com/v2/users/7")
            let session = URLSession.stubbed(
                NetworkStub(requested, redirect: .permanentRedirect, to: expected),
                NetworkStub(expected, respond: StubbedResponse(status: .notFound))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(requested).execute()
            }
            let error = try #require(await #expect(throws: HTTPClientError.self) { try await execute() })

            #expect(error == HTTPClientError.notFound)
            #expect(error.url == expected)
        }
    }

    @Test("A 5xx after a redirect throws an HTTPServerError carrying the redirect's target")
    func serverErrorAfterRedirectCarriesTarget() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/v1/users")
            let expected = #URL("https://api.example.com/v2/users")
            let session = URLSession.stubbed(
                NetworkStub(requested, redirect: .temporaryRedirect, to: expected),
                NetworkStub(expected, respond: StubbedResponse(status: .serviceUnavailable))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            func execute() async throws {
                _ = try await sut.get(requested).execute()
            }
            let error = try #require(await #expect(throws: HTTPServerError.self) { try await execute() })

            #expect(error == HTTPServerError.serviceUnavailable)
            #expect(error.url == expected)
        }
    }

    @Test("A redirected 201's relative Location resolves against the response's url, not the URL first asked for")
    func locationResolvesAgainstRedirectTarget() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/v1/users")
            let target = #URL("https://api.example.com/v2/users")
            let expected = #URL("https://api.example.com/v2/users/7")
            let session = URLSession.stubbed(
                NetworkStub(requested, method: .post, redirect: .temporaryRedirect, to: target),
                NetworkStub(target, method: .post, respond: StubbedResponse(status: .created, headerFields: [.location: "users/7"]))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            func createdLocation() async throws -> URL? {
                let output = try await sut.post(requested, body: Data("{}".utf8)).execute()
                return try output.response.headerFields.value(Location.self, context: output.url)?.url
            }

            let actual = try await createdLocation()

            #expect(actual == expected)
        }
    }

    @Test("A redirected 4xx's relative problem type resolves against the error's url")
    func problemTypeResolvesAgainstRedirectTarget() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/v1/orders")
            let target = #URL("https://api.example.com/v2/orders")
            let expected = #URL("https://api.example.com/v2/problems/out-of-credit")
            let problem = Data(#"{"type":"problems/out-of-credit","title":"You do not have enough credit."}"#.utf8)
            let session = URLSession.stubbed(
                NetworkStub(requested, method: .post, redirect: .temporaryRedirect, to: target),
                NetworkStub(target, method: .post, respond: StubbedResponse(status: .forbidden, headerFields: [.contentType: "application/problem+json"], body: problem))
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))
            func problemType() async throws -> URL? {
                do {
                    _ = try await sut.post(requested, body: Data("{}".utf8)).execute()
                    return nil
                } catch let error as HTTPClientError {
                    return try error.problemDetails()?.type
                }
            }

            let actual = try await problemType()

            #expect(actual == expected)
        }
    }

    @Test("When the session's delegate refuses a redirect, the response is that 3xx, its url the URL that answered it, against which its relative Location resolves")
    func refusedRedirectCarriesURLThatAnswered() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/v1/items")
            let expectedURL = #URL("https://api.example.com/v2/items")
            let relativeLocation = #URL("archive")
            let expectedLocation = #URL("https://api.example.com/v2/archive")
            let expectedStatus: HTTPResponse.Status = .temporaryRedirect
            let session = URLSession.stubbed(
                [
                    NetworkStub(requested, redirect: .temporaryRedirect, to: expectedURL),
                    NetworkStub(expectedURL, redirect: .temporaryRedirect, to: relativeLocation),
                    NetworkStub(expectedLocation, respond: StubbedResponse()),
                ],
                delegate: RefusingRedirect(to: expectedLocation)
            )
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(transport: Container.RESTServiceURLSessionTransport(session)))

            let actual = try await sut.get(requested).execute()

            #expect(actual.response.status == expectedStatus)
            #expect(actual.url == expectedURL)
            #expect(try actual.response.headerFields.value(Location.self, context: actual.url)?.url == expectedLocation)
        }
    }
}

/// A session delegate that refuses the redirect to one URL and lets every other be followed.
private final class RefusingRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    let refused: URL

    init(to refused: URL) {
        self.refused = refused
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(request.url == refused ? nil : request)
    }
}
