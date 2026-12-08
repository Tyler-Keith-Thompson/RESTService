// The redirects the AsyncHTTPClient transport follows itself, over an HTTPClient whose redirect
// configuration is `.disallow`, against HTTP1TestServers on Unix domain sockets: which redirects
// it follows, the method and content each sends (RFC 9110 §15.4), the fields a redirect to
// another origin loses, how a `Location` resolves (§10.2.2), the redirect limit, and a streamed
// body, which is never sent twice.
//
// An `http+unix` URL's authority is its socket's path, so a URL's origin there is the socket
// (RFC 6454 §4 reads the authority as the host). Another origin is a second server, on a socket of
// its own; a path on the same server is the same origin.
//
// Each redirect carries `Connection: close`, so the next request comes on a connection the test
// accepts. Were a redirect followed that shouldn't be, or one more request sent, nothing would
// answer it, and the test would fail on its time limit.

import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import NIOCore
import NIOHTTP1
import RESTServiceAsyncHTTPClient
import Testing

@Suite("AsyncHTTPClient transport: redirects", .timeLimit(.minutes(1)))
struct AsyncHTTPClientTransportRedirectTests {
    @Test("A 301, 302 or 303 answering a POST is followed as a GET with no body and none of the seven content-specific fields, and within the origin the other fields stay (RFC 9110 §15.4)", arguments: [
        HTTPResponseStatus.movedPermanently, .found, .seeOther,
    ])
    func methodChangingRedirectSendsNoContent(status: HTTPResponseStatus) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/forms"))
                    let body = Data("name=Ada".utf8)
                    let digest = try #require(HTTPField.Name("Digest"))
                    let custom = try #require(HTTPField.Name("X-Custom"))
                    var fields = HTTPFields()
                    fields[.contentEncoding] = "identity"
                    fields[.contentLanguage] = "en"
                    fields[.contentLocation] = "/forms/1"
                    fields[.contentType] = "application/x-www-form-urlencoded"
                    fields[.contentLength] = "\(body.count)"
                    fields[digest] = "sha-256=:X48E9qOokqqrvdts8nOJRJN3OWDUoyWxBf7kbu9DBPE=:"
                    fields[.lastModified] = "Tue, 15 Nov 1994 12:45:26 GMT"
                    fields[custom] = "kept"
                    fields[.authorization] = "Bearer token"
                    let contentFields: [String] = [
                        "Content-Encoding", "Content-Language", "Content-Location", "Content-Type", "Content-Length", "Digest", "Last-Modified",
                    ]
                    let expectedMethod: HTTPMethod = .GET
                    let expectedTarget: String = "/next"
                    let expectedContentFields: [String] = []
                    let expectedCustom: [String] = ["kept"]
                    let expectedAuthorization: [String] = ["Bearer token"]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .post, url: url, headerFields: fields), body: body) }
                    let first = try await server.accept()
                    _ = try await first.receiveRequest()
                    try await first.respond(status: status, headers: ["Location": "/next", "Connection": "close"])
                    let second = try await server.accept()
                    let actual = try await second.receiveRequest()
                    try await second.respond()
                    _ = try await sending.value

                    #expect(actual.head.method == expectedMethod)
                    #expect(actual.head.uri == expectedTarget)
                    #expect(actual.body.isEmpty)
                    #expect(contentFields.flatMap { actual.head.headers[$0] } == expectedContentFields)
                    #expect(actual.head.headers["X-Custom"] == expectedCustom)
                    #expect(actual.head.headers["Authorization"] == expectedAuthorization)
                }
            }
        }
    }

    @Test("A 307 or 308 answering a POST keeps the method, the body and the content-specific fields (RFC 9110 §15.4.8, §15.4.9)", arguments: [
        HTTPResponseStatus.temporaryRedirect, .permanentRedirect,
    ])
    func methodKeepingRedirectResendsContent(status: HTTPResponseStatus) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/forms"))
                    let expectedBody = Data("name=Ada".utf8)
                    let digest = try #require(HTTPField.Name("Digest"))
                    var fields = HTTPFields()
                    fields[.contentEncoding] = "identity"
                    fields[.contentLanguage] = "en"
                    fields[.contentLocation] = "/forms/1"
                    fields[.contentType] = "application/x-www-form-urlencoded"
                    fields[.contentLength] = "\(expectedBody.count)"
                    fields[digest] = "sha-256=:X48E9qOokqqrvdts8nOJRJN3OWDUoyWxBf7kbu9DBPE=:"
                    fields[.lastModified] = "Tue, 15 Nov 1994 12:45:26 GMT"
                    let expectedMethod: HTTPMethod = .POST
                    let expectedTarget: String = "/next"
                    let expectedContentFields: [String: [String]] = [
                        "Content-Encoding": ["identity"],
                        "Content-Language": ["en"],
                        "Content-Location": ["/forms/1"],
                        "Content-Type": ["application/x-www-form-urlencoded"],
                        "Content-Length": ["\(expectedBody.count)"],
                        "Digest": ["sha-256=:X48E9qOokqqrvdts8nOJRJN3OWDUoyWxBf7kbu9DBPE=:"],
                        "Last-Modified": ["Tue, 15 Nov 1994 12:45:26 GMT"],
                    ]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .post, url: url, headerFields: fields), body: expectedBody) }
                    let first = try await server.accept()
                    _ = try await first.receiveRequest()
                    try await first.respond(status: status, headers: ["Location": "/next", "Connection": "close"])
                    let second = try await server.accept()
                    let actual = try await second.receiveRequest()
                    try await second.respond()
                    _ = try await sending.value

                    let actualContentFields = Dictionary(uniqueKeysWithValues: expectedContentFields.keys.map { ($0, actual.head.headers[$0]) })
                    #expect(actual.head.method == expectedMethod)
                    #expect(actual.head.uri == expectedTarget)
                    #expect(actual.body == expectedBody)
                    #expect(actualContentFields == expectedContentFields)
                }
            }
        }
    }

    @Test("A redirect to another origin drops every field sent and Authorization, Cookie and Proxy-Authorization but keeps a 307's content fields, and no later redirect, within that origin or back to the first, brings them back (RFC 9110 §15.4)")
    func leavingOriginDropsSentFields() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { first in
                try await HTTP1TestServer.withServer { other in
                    try await HTTPClient.withHTTPClient(eventLoopGroup: first.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                        let url = try #require(first.url("/a"))
                        let otherOrigin = try #require(other.url("/b"))
                        let backToFirst = try #require(first.url("/d"))
                        let body = Data("payload".utf8)
                        let custom = try #require(HTTPField.Name("X-Custom"))
                        var fields = HTTPFields()
                        fields[custom] = "secret"
                        fields[.authorization] = "Bearer token"
                        fields[.proxyAuthorization] = "Basic cHJveHk6cGFzcw=="
                        fields[.cookie] = "session=1"
                        fields[.contentType] = "text/plain"
                        let removed: [String] = ["X-Custom", "Authorization", "Proxy-Authorization", "Cookie"]
                        let expectedTargets: [String] = ["/b", "/c", "/d"]
                        let expectedMethods: [HTTPMethod] = [.POST, .POST, .POST]
                        let expectedBodies: [Data] = [body, body, body]
                        let expectedContentTypes: [[String]] = [["text/plain"], ["text/plain"], ["text/plain"]]
                        let expectedRemoved: [[String]] = [[], [], []]
                        let expectedURL = backToFirst
                        Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                        let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                        let sending = Task { try await sut.send(HTTPRequest(method: .post, url: url, headerFields: fields), body: body) }
                        let firstConnection = try await first.accept()
                        _ = try await firstConnection.receiveRequest()
                        try await firstConnection.respond(status: .temporaryRedirect, headers: ["Location": otherOrigin.absoluteString, "Connection": "close"])
                        let leftConnection = try await other.accept()
                        let left = try await leftConnection.receiveRequest()
                        try await leftConnection.respond(status: .temporaryRedirect, headers: ["Location": "/c", "Connection": "close"])
                        let withinConnection = try await other.accept()
                        let within = try await withinConnection.receiveRequest()
                        try await withinConnection.respond(status: .temporaryRedirect, headers: ["Location": backToFirst.absoluteString, "Connection": "close"])
                        let backConnection = try await first.accept()
                        let back = try await backConnection.receiveRequest()
                        try await backConnection.respond()
                        let actual = try await sending.value

                        let received = [left, within, back]
                        #expect(received.map(\.head.uri) == expectedTargets)
                        #expect(received.map(\.head.method) == expectedMethods)
                        #expect(received.map(\.body) == expectedBodies)
                        #expect(received.map { $0.head.headers["Content-Type"] } == expectedContentTypes)
                        #expect(received.map { request in removed.flatMap { request.head.headers[$0] } } == expectedRemoved)
                        #expect(actual.url == expectedURL)
                    }
                }
            }
        }
    }

    @Test("A redirect to another origin keeps the configuration's User-Agent while it drops the configured Authorization and Cookie (RFC 9110 §10.1.5, §15.4)")
    func leavingOriginKeepsConfiguredUserAgent() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { first in
                try await HTTP1TestServer.withServer { other in
                    try await HTTPClient.withHTTPClient(eventLoopGroup: first.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                        let url = try #require(first.url("/a"))
                        let otherOrigin = try #require(other.url("/b"))
                        let userAgent = try UserAgent(Product(name: "Weather", version: "2.4"), [.comment("server")])
                        let removed: [String] = ["Authorization", "Cookie"]
                        let expectedUserAgents: [[String]] = [["Weather/2.4 (server)"], ["Weather/2.4 (server)"]]
                        let expectedTarget: String = "/b"
                        let expectedRemoved: [String] = []
                        Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                        Container.RESTService.useProduction()
                        Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                        let configuration = RESTServiceConfiguration(
                            headerFields: [.authorization: "Bearer token", .cookie: "session=1"],
                            userAgent: userAgent,
                            httpClient: httpClient
                        )
                        let sut = Container.RESTService(configuration)

                        let sending = Task { try await sut.get(url).execute() }
                        let firstConnection = try await first.accept()
                        let sent = try await firstConnection.receiveRequest()
                        try await firstConnection.respond(status: .found, headers: ["Location": otherOrigin.absoluteString, "Connection": "close"])
                        let otherConnection = try await other.accept()
                        let actual = try await otherConnection.receiveRequest()
                        try await otherConnection.respond()
                        _ = try await sending.value

                        #expect(actual.head.uri == expectedTarget)
                        #expect([sent, actual].map { $0.head.headers["User-Agent"] } == expectedUserAgents)
                        #expect(removed.flatMap { actual.head.headers[$0] } == expectedRemoved)
                    }
                }
            }
        }
    }

    @Test("A redirect to another origin keeps the User-Agent the request modifier set while it drops the modifier's other fields (RFC 9110 §10.1.5, §15.4)")
    func leavingOriginKeepsModifierUserAgent() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { first in
                try await HTTP1TestServer.withServer { other in
                    try await HTTPClient.withHTTPClient(eventLoopGroup: first.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                        let url = try #require(first.url("/a"))
                        let otherOrigin = try #require(other.url("/b"))
                        let sessionToken = try #require(HTTPField.Name("X-Session-Token"))
                        let userAgent = try UserAgent(Product(name: "Weather", version: "2.4"))
                        let removed: [String] = ["X-Session-Token", "Authorization"]
                        let expectedUserAgent: [String] = ["Weather/2.4"]
                        let expectedTarget: String = "/b"
                        let expectedRemoved: [String] = []
                        Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                        Container.RESTService.useProduction()
                        Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                        let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                        let sending = Task {
                            try await sut.get(url) { request in
                                var request = request
                                request.headerFields.setValue(userAgent)
                                request.headerFields[sessionToken] = "secret"
                                request.headerFields[.authorization] = "Bearer token"
                                return request
                            }.execute()
                        }
                        let firstConnection = try await first.accept()
                        _ = try await firstConnection.receiveRequest()
                        try await firstConnection.respond(status: .found, headers: ["Location": otherOrigin.absoluteString, "Connection": "close"])
                        let otherConnection = try await other.accept()
                        let actual = try await otherConnection.receiveRequest()
                        try await otherConnection.respond()
                        _ = try await sending.value

                        #expect(actual.head.uri == expectedTarget)
                        #expect(actual.head.headers["User-Agent"] == expectedUserAgent)
                        #expect(removed.flatMap { actual.head.headers[$0] } == expectedRemoved)
                    }
                }
            }
        }
    }

    @Test("A 303 answering a HEAD is followed as a HEAD (RFC 9110 §15.4.4)")
    func seeOtherAnsweringHeadStaysHead() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/a"))
                    let expectedMethod: HTTPMethod = .HEAD
                    let expectedTarget: String = "/b"
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .head, url: url), body: nil) }
                    let first = try await server.accept()
                    _ = try await first.receiveRequest()
                    try await first.respond(status: .seeOther, headers: ["Location": "/b", "Connection": "close"])
                    let second = try await server.accept()
                    let actual = try await second.receiveRequest()
                    try await second.respond()
                    _ = try await sending.value

                    #expect(actual.head.method == expectedMethod)
                    #expect(actual.head.uri == expectedTarget)
                }
            }
        }
    }

    // A 300 leaves the choice to the user agent (RFC 9110 §15.4.1), a 304 isn't a redirect
    // (§15.4.5), a 305 is deprecated (§15.4.6), and a redirect needs a Location to follow
    // (§15.4): `a b` isn't a URI-reference (§10.2.2).
    @Test("A 300, 304 or 305, and a 3xx with no Location or one that can't be read, is the answer, from the URL the request was sent to (RFC 9110 §15.4)", arguments: [
        (status: HTTPResponseStatus.multipleChoices, location: "/b" as String?),
        (status: .notModified, location: "/b"),
        (status: .useProxy, location: "/b"),
        (status: .found, location: nil),
        (status: .movedPermanently, location: "a b"),
    ])
    func unfollowedRedirectIsTheAnswer(answer: (status: HTTPResponseStatus, location: String?)) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/a"))
                    let expectedStatus = HTTPResponse.Status(code: Int(answer.status.code))
                    let expectedURL = url
                    var headers: HTTPHeaders = ["Connection": "close"]
                    if let location = answer.location {
                        headers.add(name: "Location", value: location)
                    }
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: answer.status, headers: headers)
                    let actual = try await sending.value

                    #expect(actual.response.status == expectedStatus)
                    #expect(actual.url == expectedURL)
                }
            }
        }
    }

    @Test("A redirect that would send a streamed body again, a 307 or 308, or a 301 answering a PUT, isn't followed: it is the answer (RFC 9110 §15.4)", arguments: [
        (status: HTTPResponseStatus.temporaryRedirect, method: HTTPRequest.Method.post),
        (status: .permanentRedirect, method: .post),
        (status: .movedPermanently, method: .put),
    ])
    func streamedBodyNeverSentAgain(redirect: (status: HTTPResponseStatus, method: HTTPRequest.Method)) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/uploads"))
                    let expectedStatus = HTTPResponse.Status(code: Int(redirect.status.code))
                    let expectedURL = url
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let body = HTTPBody(AsyncStream { feed in
                        feed.yield(ArraySlice("upload".utf8))
                        feed.finish()
                    }, length: .unknown)

                    let streaming = Task {
                        let answer = try await sut.stream(HTTPRequest(method: redirect.method, url: url), body: body)
                        for try await _ in answer.body {}
                        return answer
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: redirect.status, headers: ["Location": "/elsewhere", "Connection": "close"])
                    let actual = try await streaming.value

                    #expect(actual.response.status == expectedStatus)
                    #expect(actual.url == expectedURL)
                }
            }
        }
    }

    @Test("A 302 or 303 answering a streamed POST is followed as a GET with no body (RFC 9110 §15.4)", arguments: [
        HTTPResponseStatus.found, .seeOther,
    ])
    func streamedBodyRedirectToGETFollowed(status: HTTPResponseStatus) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/uploads"))
                    let expectedSentBody = Data("upload".utf8)
                    let expectedMethod: HTTPMethod = .GET
                    let expectedTarget: String = "/uploads/1"
                    let expectedBody = Data("stored".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)
                    let body = HTTPBody(AsyncStream { feed in
                        feed.yield(ArraySlice("upload".utf8))
                        feed.finish()
                    }, length: .unknown)

                    let streaming = Task {
                        let answer = try await sut.stream(HTTPRequest(method: .post, url: url), body: body)
                        var received = Data()
                        for try await chunk in answer.body {
                            received.append(contentsOf: chunk)
                        }
                        return received
                    }
                    let first = try await server.accept()
                    let sent = try await first.receiveRequest()
                    try await first.respond(status: status, headers: ["Location": "/uploads/1", "Connection": "close"])
                    let second = try await server.accept()
                    let followed = try await second.receiveRequest()
                    try await second.respond(body: expectedBody)
                    let actual = try await streaming.value

                    #expect(sent.body == expectedSentBody)
                    #expect(followed.head.method == expectedMethod)
                    #expect(followed.head.uri == expectedTarget)
                    #expect(followed.body.isEmpty)
                    #expect(actual == expectedBody)
                }
            }
        }
    }

    @Test("With maximumRedirects N, N redirects are followed, and the answer's url is the last request's URL, buffered or streamed", arguments: [1, 3], [false, true])
    func followsUpToLimit(maximumRedirects: Int, streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/0"))
                    let expectedTargets = (0 ... maximumRedirects).map { "/\($0)" }
                    let expectedURL = try #require(server.url("/\(maximumRedirects)"))
                    let expectedStatus: HTTPResponse.Status = .ok
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient, maximumRedirects: maximumRedirects))

                    let sending = Task {
                        guard streamed else {
                            let answer = try await sut.get(url).execute()
                            return (status: answer.response.status, url: answer.url)
                        }
                        return try await sut.streamRequest(url) { (status: $0.response.status, url: $0.url) }.execute()
                    }
                    var actualTargets: [String] = []
                    for index in 0 ..< maximumRedirects {
                        let connection = try await server.accept()
                        actualTargets.append(try await connection.receiveRequest().head.uri)
                        try await connection.respond(status: .found, headers: ["Location": "/\(index + 1)", "Connection": "close"])
                    }
                    let last = try await server.accept()
                    actualTargets.append(try await last.receiveRequest().head.uri)
                    try await last.respond()
                    let actual = try await sending.value

                    #expect(actualTargets == expectedTargets)
                    #expect(actual.status == expectedStatus)
                    #expect(actual.url == expectedURL)
                }
            }
        }
    }

    @Test("With maximumRedirects N, the redirect after the Nth throws transportFailed(.other), buffered or streamed (RFC 9110 §15.4)", arguments: [1, 3], [false, true])
    func failsPastLimit(maximumRedirects: Int, streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/0"))
                    let expectedTargets = (0 ... maximumRedirects).map { "/\($0)" }
                    let expected = TransportFailure.other
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient, maximumRedirects: maximumRedirects))

                    let sending = Task {
                        if streamed {
                            _ = try await sut.streamRequest(url) { $0.response.status }.execute()
                        } else {
                            _ = try await sut.get(url).execute()
                        }
                    }
                    var actualTargets: [String] = []
                    for index in 0 ... maximumRedirects {
                        let connection = try await server.accept()
                        actualTargets.append(try await connection.receiveRequest().head.uri)
                        try await connection.respond(status: .found, headers: ["Location": "/\(index + 1)", "Connection": "close"])
                    }

                    func awaitAnswer() async throws {
                        try await sending.value
                    }
                    let actual = await #expect(throws: RESTServiceError.self) { try await awaitAnswer() }

                    let actualFailure: TransportFailure? = if case .transportFailed(let failure, _) = actual { failure } else { nil }
                    #expect(actualFailure == expected)
                    #expect(actualTargets == expectedTargets)
                }
            }
        }
    }

    @Test("With maximumRedirects 0, a redirect is the answer, buffered or streamed", arguments: [false, true])
    func zeroLimitAnswersWithRedirect(streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/0"))
                    let expectedStatus: HTTPResponse.Status = .found
                    let expectedURL = url
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient, maximumRedirects: 0))

                    let sending = Task {
                        guard streamed else {
                            let answer = try await sut.get(url).execute()
                            return (status: answer.response.status, url: answer.url)
                        }
                        return try await sut.streamRequest(url) { (status: $0.response.status, url: $0.url) }.execute()
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.respond(status: .found, headers: ["Location": "/1", "Connection": "close"])
                    let actual = try await sending.value

                    #expect(actual.status == expectedStatus)
                    #expect(actual.url == expectedURL)
                }
            }
        }
    }

    @Test("A relative Location resolves against the URL that answered (RFC 9110 §10.2.2, RFC 3986 §5.2)", arguments: [
        (requested: "/dir/page?q=1", location: "other?x=2", expectedTarget: "/dir/other?x=2"),
        (requested: "/dir/page", location: "../up", expectedTarget: "/up"),
        (requested: "/dir/page", location: "?only=query", expectedTarget: "/dir/page?only=query"),
        (requested: "/dir/page", location: "/absolute", expectedTarget: "/absolute"),
    ])
    func relativeLocationResolvesAgainstAnsweringURL(redirect: (requested: String, location: String, expectedTarget: String)) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url(redirect.requested))
                    let expectedTarget = redirect.expectedTarget
                    let expectedURL = try #require(server.url(redirect.expectedTarget))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let first = try await server.accept()
                    _ = try await first.receiveRequest()
                    try await first.respond(status: .found, headers: ["Location": redirect.location, "Connection": "close"])
                    let second = try await server.accept()
                    let followed = try await second.receiveRequest()
                    try await second.respond()
                    let actual = try await sending.value

                    #expect(followed.head.uri == expectedTarget)
                    #expect(actual.url.absoluteString == expectedURL.absoluteString)
                }
            }
        }
    }

    // RFC 9110 §10.2.2: "If the Location value provided in a 3xx (Redirection) response does not
    // have a fragment component, a user agent MUST process the redirection as if the value
    // inherits the fragment component of the URI reference used to generate the target URI." No
    // fragment is ever sent, so the server sees only the paths, and the answer's url shows which
    // fragment the redirect kept.
    @Test("A Location without a fragment inherits the answering URL's, and one with a fragment keeps its own (RFC 9110 §10.2.2)", arguments: [
        (secondLocation: "/c", expectedFragment: "section"),
        (secondLocation: "/c#other", expectedFragment: "other"),
    ])
    func fragmentInherited(redirect: (secondLocation: String, expectedFragment: String)) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/a"))
                    let last = try #require(server.url("/c"))
                    let expectedTargets: [String] = ["/a", "/b", "/c"]
                    let expectedURL = "\(last.absoluteString)#\(redirect.expectedFragment)"
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let first = try await server.accept()
                    let firstTarget = try await first.receiveRequest().head.uri
                    try await first.respond(status: .found, headers: ["Location": "/b#section", "Connection": "close"])
                    let second = try await server.accept()
                    let secondTarget = try await second.receiveRequest().head.uri
                    try await second.respond(status: .found, headers: ["Location": redirect.secondLocation, "Connection": "close"])
                    let third = try await server.accept()
                    let thirdTarget = try await third.receiveRequest().head.uri
                    try await third.respond()
                    let actual = try await sending.value

                    #expect([firstTarget, secondTarget, thirdTarget] == expectedTargets)
                    #expect(actual.url.absoluteString == expectedURL)
                }
            }
        }
    }
}
