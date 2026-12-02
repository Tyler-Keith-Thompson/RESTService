// RFC 9110 §9.3.8: "A client MUST NOT generate fields in a TRACE request containing sensitive data
// that might be disclosed by the response. For example, it would be foolish for a user agent to
// send stored user credentials (Section 11) or cookies [COOKIE] in a TRACE request." Pinned over
// the URLSession transport with cookies in the stubbed session's own cookie storage.
//
// What a stub can see differs by platform. On Linux, swift-corelibs-foundation 6.4.3 sets the
// stored cookies on the request as it makes the task (URLSession.swift:538-540,
// Configuration.swift:113-124), before any URLProtocol, so the stub sees them as a Cookie field.
// On Apple platforms the system's own HTTP protocol adds them, and a stub stands in for that
// protocol, so a stub never sees a stored cookie there (a GET's doesn't reach it either). What
// decides whether the system's protocol adds them is the request's `httpShouldHandleCookies`, which
// the stub records; sent to a loopback server with the session's stored cookie, a TRACE with it
// off went with no Cookie, a GET and a TRACE with it on went with the stored one, and a 307 kept it
// off. So on Apple platforms these tests show the flag the request is sent with, not the bytes.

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

@Suite("URLSession transport: a TRACE carries no stored cookie (RFC 9110 §9.3.8)", .timeLimit(.minutes(1)))
struct URLSessionTransportTraceCookieTests {
    @Test("A request other than a TRACE goes with the cookies the session stores for its URL", arguments: [HTTPRequest.Method.get, .post, .delete])
    func otherMethodsCarryStoredCookies(method: HTTPRequest.Method) async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let stored = try #require(HTTPCookie(properties: [.domain: "api.example.com", .path: "/", .name: "stored", .value: "1"]))
            let session = URLSession.stubbed(NetworkStub(url, method: method, respond: StubbedResponse()))
            let cookieStorage = try #require(session.configuration.httpCookieStorage)
            cookieStorage.setCookie(stored)
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.request(url, method: method).execute()

            #if canImport(Darwin)
            let actual = try #require(session.receivedURLRequests.last)
            #expect(actual.httpShouldHandleCookies)
            #else
            let expected: String = "stored=1"
            let actual = try #require(session.receivedRequests.last)
            #expect(actual.headerFields[.cookie] == expected)
            #endif
        }
    }

    #if canImport(Darwin)
    @Test("A TRACE is sent with cookie handling off, so the cookies the session stores for its URL don't go")
    func traceLeavesStoredCookiesOut() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let stored = try #require(HTTPCookie(properties: [.domain: "api.example.com", .path: "/", .name: "stored", .value: "1"]))
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let cookieStorage = try #require(session.configuration.httpCookieStorage)
            cookieStorage.setCookie(stored)
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.trace(url).execute()

            let actual = try #require(session.receivedURLRequests.last)
            #expect(actual.httpMethod == "TRACE")
            #expect(!actual.httpShouldHandleCookies)
            #expect(actual.value(forHTTPHeaderField: "Cookie") == nil)
        }
    }

    @Test("A streamed TRACE is sent with cookie handling off too")
    func streamedTraceLeavesStoredCookiesOut() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let stored = try #require(HTTPCookie(properties: [.domain: "api.example.com", .path: "/", .name: "stored", .value: "1"]))
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let cookieStorage = try #require(session.configuration.httpCookieStorage)
            cookieStorage.setCookie(stored)
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            try await sut.streamRequest(url, method: .trace) { _ in () }.execute()

            let actual = try #require(session.receivedURLRequests.last)
            #expect(actual.httpMethod == "TRACE")
            #expect(!actual.httpShouldHandleCookies)
        }
    }

    // URLSession hands the session's delegate a request that keeps the flag; this delegate answers
    // with one it built itself, which has it on, so only the transport can turn it off again.
    @Test("A TRACE's redirect is sent with cookie handling off, even when the session's delegate answers with a request of its own")
    func traceRedirectLeavesStoredCookiesOut() async throws {
        try await withTestContainer {
            let requested = #URL("https://api.example.com/users")
            let location = #URL("https://api.example.com/people")
            let expectedURLs: [URL?] = [requested, location]
            let expectedCookieHandling: [Bool] = [false, false]
            let stored = try #require(HTTPCookie(properties: [.domain: "api.example.com", .path: "/", .name: "stored", .value: "1"]))
            let session = URLSession.stubbed(
                [NetworkStub(requested, method: .trace, to: location), NetworkStub(location, method: .trace, respond: StubbedResponse())],
                delegate: RebuildingRedirects()
            )
            let cookieStorage = try #require(session.configuration.httpCookieStorage)
            cookieStorage.setCookie(stored)
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.trace(requested).execute()

            let actual = session.receivedURLRequests.map(\.httpShouldHandleCookies)
            #expect(session.receivedRequests.map(\.url) == expectedURLs)
            #expect(actual == expectedCookieHandling)
        }
    }
    #else
    // swift-corelibs-foundation 6.4.3 sets the stored cookies whatever the request's
    // `httpShouldHandleCookies` says, so the transport can't send such a TRACE without them.
    @Test("On Linux, a TRACE to a URL the session stores cookies for throws invalidRequest and sends nothing")
    func traceWithStoredCookiesThrows() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let stored = try #require(HTTPCookie(properties: [.domain: "api.example.com", .path: "/", .name: "stored", .value: "1"]))
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let cookieStorage = try #require(session.configuration.httpCookieStorage)
            cookieStorage.setCookie(stored)
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            func trace() async throws {
                _ = try await sut.trace(url).execute()
            }

            await #expect(throws: RESTServiceError.invalidRequest) { try await trace() }

            #expect(session.receivedRequests.isEmpty)
        }
    }
    #endif

    @Test("A TRACE to a URL the session stores no cookie for is sent, with no Cookie")
    func traceWithoutStoredCookiesIsSent() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let elsewhere = try #require(HTTPCookie(properties: [.domain: "other.example.net", .path: "/", .name: "stored", .value: "1"]))
            let expectedMethods: [HTTPRequest.Method] = [.trace]
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            let cookieStorage = try #require(session.configuration.httpCookieStorage)
            cookieStorage.setCookie(elsewhere)
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.trace(url).execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(session.receivedRequests.map(\.method) == expectedMethods)
            #expect(actual.headerFields[.cookie] == nil)
        }
    }

    @Test("A TRACE sends a Cookie its request modifier sets, as the caller chose it")
    func traceSendsTheModifiersCookie() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/users")
            let expected: String = "chosen=1"
            let session = URLSession.stubbed(NetworkStub(url, method: .trace, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let configuration = RESTServiceConfiguration(session: session)
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(configuration)

            _ = try await sut.trace(url) { request in
                var request = request
                request.headerFields[.cookie] = expected
                return request
            }.execute()

            let actual = try #require(session.receivedRequests.last)
            #expect(actual.headerFields[.cookie] == expected)
        }
    }
}

#if canImport(Darwin)
/// A session delegate that follows every redirect with a request it builds itself from the
/// offered one's URL and method, so the request has URLRequest's defaults.
private final class RebuildingRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let url = request.url else { return completionHandler(nil) }
        var rebuilt = URLRequest(url: url)
        rebuilt.httpMethod = request.httpMethod
        completionHandler(rebuilt)
    }
}
#endif
