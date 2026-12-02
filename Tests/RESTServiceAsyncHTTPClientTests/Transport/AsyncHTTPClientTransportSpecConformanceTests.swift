// RFC 9110 rules the client leaves to swift-http-types and AsyncHTTPClient, pinned over the
// AsyncHTTPClient transport against an HTTP1TestServer: a field value never goes out holding CR,
// LF or NUL (§5.5), a request URL's userinfo is never sent (§4.2.4), and a target URI of 8000
// octets is sent and answered (§4.1).
//
// The server reads each request head with NIO's HTTP/1.1 parser, so a test sees the request line's
// target and every field line as they came over the socket: a CR LF sent raw inside a value would
// arrive as a field line of its own, and a NUL would fail the parse.
//
// The server listens on a Unix domain socket, reached through an `http+unix` URL whose authority
// names the socket. AsyncHTTPClient sends no Host field to a socket (its ConnectionTarget has no
// host there, RequestValidation.swift's addHostIfNeeded in AsyncHTTPClient 1.37.1), and for a
// TCP host it makes Host from the URL's host and port alone. So the userinfo test checks the
// target and every field line that was sent, and the URL AsyncHTTPClient was handed, which the
// answer carries back: with no userinfo there, AsyncHTTPClient has none to put in a Host.

import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
import NIOHTTP1
import RESTServiceAsyncHTTPClient
import Testing

@Suite("AsyncHTTPClient transport: RFC 9110 rules left to swift-http-types and AsyncHTTPClient", .timeLimit(.minutes(1)))
struct AsyncHTTPClientTransportSpecConformanceTests {
    @Test("A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)", arguments: [
        ("a\rb", "a b"),
        ("a\nb", "a b"),
        ("a\u{0}b", "a b"),
        ("a\r\nX-Smuggled: yes", "a  X-Smuggled: yes"),
    ], [false, true])
    func controlCharactersNeverSentRaw(raw: (value: String, expected: String), lenient: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { httpClient in
                    let url = try #require(server.url("/users"))
                    let name = try #require(HTTPField.Name("X-Injected"))
                    // Both spellings that take a value as it comes: `value:` legalizes every
                    // control character but HTAB, `lenientValue:` only CR, LF and NUL.
                    let field = lenient ? HTTPField(name: name, lenientValue: Array(raw.value.utf8)) : HTTPField(name: name, value: raw.value)
                    let expectedValue: [String] = [raw.expected]
                    let expectedSmuggled: [String] = []
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url, headerFields: HTTPFields([field])), body: nil) }
                    let connection = try await server.accept()
                    let actual = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await sending.value

                    #expect(actual.head.headers["X-Injected"] == expectedValue)
                    #expect(actual.head.headers["X-Smuggled"] == expectedSmuggled)
                }
            }
        }
    }

    @Test("A request URL's userinfo is sent in neither the request target nor any field, and the request is answered (RFC 9110 §4.2.4)")
    func userinfoNeverSent() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { httpClient in
                    let expectedURL = try #require(server.url("/users?page=2"))
                    var components = try #require(URLComponents(url: expectedURL, resolvingAgainstBaseURL: false))
                    components.user = "user"
                    components.password = "pass"
                    let url = try #require(components.url)
                    try #require(url.user == "user")
                    let expectedTarget: String = "/users?page=2"
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task { try await sut.get(url).execute() }
                    let connection = try await server.accept()
                    let actual = try await connection.receiveRequest()
                    try await connection.respond()
                    let answer = try await sending.value

                    let userinfoLines = actual.head.headers.filter { $0.value.contains("user:pass") }
                    #expect(answer.url == expectedURL)
                    #expect(actual.head.uri == expectedTarget)
                    #expect(actual.head.headers["Authorization"].isEmpty)
                    #expect(userinfoLines.isEmpty)
                }
            }
        }
    }

    @Test("A request whose target URI is 8000 octets is sent whole and answered (RFC 9110 §4.1)")
    func eightThousandOctetURIAnswered() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup) { httpClient in
                    let expectedLength: Int = 8000
                    let root = try #require(server.url("/"))
                    let expectedTarget = "/" + String(repeating: "a", count: expectedLength - root.absoluteString.utf8.count)
                    let url = try #require(server.url(expectedTarget))
                    try #require(url.absoluteString.utf8.count == expectedLength)
                    let expectedStatus: HTTPResponse.Status = .ok
                    let expectedBody = Data("answered".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport(httpClient)

                    let sending = Task { try await sut.send(HTTPRequest(method: .get, url: url), body: nil) }
                    let connection = try await server.accept()
                    let received = try await connection.receiveRequest()
                    try await connection.respond(body: expectedBody)
                    let actual = try await sending.value

                    #expect(actual.response.status == expectedStatus)
                    #expect(actual.data == expectedBody)
                    #expect(received.head.uri == expectedTarget)
                }
            }
        }
    }
}
