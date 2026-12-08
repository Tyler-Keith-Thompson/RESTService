// RFC 9110 rules the client leaves to swift-http-types and AsyncHTTPClient, pinned over the
// AsyncHTTPClient transport against an HTTP1TestServer: a field value never goes out holding CR,
// LF or NUL, nor reaches the caller holding one (§5.5), interim 1xx responses before the final
// one are read and passed over (§15.2), a redirect cycle ends in a transport failure at the
// transport's redirect limit (§15.4; its other redirect rules are
// AsyncHTTPClientTransportRedirectTests'), a request URL's userinfo is never sent (§4.2.4), a
// target URI of 8000 octets is sent and answered (§4.1), and, from RFC 3986 (§2.4, §7.2), a
// request URL's percent-encoded octets are sent as written.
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
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let name = try #require(HTTPField.Name("X-Injected"))
                    // Both spellings that take a value as it comes: `value:` legalizes every
                    // control character but HTAB, `lenientValue:` only CR, LF and NUL.
                    let field = lenient ? HTTPField(name: name, lenientValue: Array(raw.value.utf8)) : HTTPField(name: name, value: raw.value)
                    let expectedValue: [String] = [raw.expected]
                    let expectedSmuggled: [String] = []
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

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

    // The recipient's half of §5.5: "a recipient of CR, LF, or NUL within a field value MUST
    // either reject the message or replace each of those characters with SP before further
    // processing or forwarding of that message." The server writes each response's bytes itself,
    // past NIO's encoder and its header validation, which would refuse every one of these values.
    // AsyncHTTPClient reads the head with NIO's HTTP/1.1 parser (llhttp, with no lenient flag
    // set), which refuses each, so the message is rejected and the caller gets `other`, a response
    // the transport couldn't read. What each field line is on the wire:
    // - a CR inside the value is a bare CR, which RFC 9112 §2.2 has a recipient "consider that
    //   element to be invalid or replace each bare CR with SP";
    // - a NUL inside the value is NUL, which only §5.5 speaks to;
    // - an LF inside the value is a bare LF, which RFC 9112 §2.2 lets a recipient read as the
    //   line's end ("MAY recognize a single LF as a line terminator"): read that way, `a\nb` would
    //   leave `b` a line with no colon, and `a\nX-Smuggled: yes` would inject a field of its own.
    //   A CR LF inside a value can't be written: it ends the field line, so the next line is a
    //   field of its own, as the server meant;
    // - a CR LF followed by SP or HTAB is obs-fold (RFC 9112 §5.2), the one way a CR LF stays
    //   inside a value on the wire.
    @Test("A response field value holding CR, LF or NUL is rejected: the caller gets TransportFailure.other, never the value (RFC 9110 §5.5)", arguments: [
        "X-Injected: a\rb\r\n",
        "X-Injected: a\u{0}b\r\n",
        "X-Injected: a\nb\r\n",
        "X-Injected: a\nX-Smuggled: yes\r\n",
        "X-Injected: a\r\n b\r\n",
        "X-Injected: a\r\n\tb\r\n",
    ], [false, true])
    func controlCharactersNeverReceivedRaw(fieldLine: String, streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let response = Data("HTTP/1.1 200 OK\r\n\(fieldLine)Content-Length: 8\r\n\r\nanswered".utf8)
                    let expected = TransportFailure.other
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task {
                        let request = HTTPRequest(method: .get, url: url)
                        if streamed {
                            _ = try await sut.stream(request, body: nil)
                        } else {
                            _ = try await sut.send(request, body: nil)
                        }
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.writeUnencoded(response)

                    func awaitAnswer() async throws {
                        try await sending.value
                    }
                    await #expect(throws: expected) { try await awaitAnswer() }
                }
            }
        }
    }

    // RFC 9110 §5.5: "A recipient SHOULD treat other allowed octets in field content (i.e.,
    // obs-text) as opaque data." Over AsyncHTTPClient obs-text that isn't UTF-8 is lost before the
    // transport sees it: NIO's HTTP/1.1 decoder makes each field value a String with
    // `String(decoding:as: UTF8.self)` (HTTPDecoder.swift in swift-nio 2.105.2), which replaces
    // each byte that isn't part of UTF-8 with U+FFFD, and AsyncHTTPClient hands the transport
    // those Strings. So the byte 0xE9, alone or in a quoted-string, reaches HTTPFields as U+FFFD's
    // three bytes, and no API of either package has the byte the server sent. A value that is
    // UTF-8, such as `é` as C3 A9, arrives intact. The server writes each response's bytes itself,
    // past NIO's encoder.
    @Test("A response field value holding obs-text that isn't UTF-8 reaches HTTPFields with each such byte replaced by U+FFFD, and one that is UTF-8 arrives intact (RFC 9110 §5.5)", arguments: [
        (line: Array("X-Test: caf".utf8) + [0xE9], expected: "caf\u{FFFD}"),
        (line: Array("X-Test: \"caf".utf8) + [0xE9] + Array("\"".utf8), expected: "\"caf\u{FFFD}\""),
        (line: Array("X-Test: caf".utf8) + [0xC3, 0xA9], expected: "caf\u{E9}"),
    ], [false, true])
    func obsTextReceived(field: (line: [UInt8], expected: String), streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let name = try #require(HTTPField.Name("X-Test"))
                    let response = Data("HTTP/1.1 200 OK\r\n".utf8) + Data(field.line) + Data("\r\nContent-Length: 8\r\n\r\nanswered".utf8)
                    let expectedValues: [String] = [field.expected]
                    let expectedBytes: [[UInt8]] = [Array(field.expected.utf8)]
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

                    let sending = Task {
                        let request = HTTPRequest(method: .get, url: url)
                        guard streamed else { return try await sut.send(request, body: nil).response }
                        let answer = try await sut.stream(request, body: nil)
                        for try await _ in answer.body {}
                        return answer.response
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.writeUnencoded(response)
                    let actual = try await sending.value

                    #expect(actual.headerFields[values: name] == expectedValues)
                    #expect(actual.headerFields[fields: name].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
                }
            }
        }
    }

    // RFC 9110 §15.2: "A client MUST be able to parse one or more 1xx responses received prior
    // to a final response, even if the client does not expect one. A user agent MAY ignore
    // unexpected 1xx responses." The request sends no Expect, so none of these is expected. The
    // server writes each response's bytes itself, past NIO's encoder, and flushes each interim
    // response on its own. AsyncHTTPClient has its HTTP/1.1 decoder forward interim heads
    // (`informationalResponseStrategy: .forward`), and its request state machine passes over
    // every head below 200 but 101 (HTTPRequestStateMachine's receivedHTTPResponseHead in
    // AsyncHTTPClient 1.37.1). So the caller sees only the final response: its status, its fields
    // and its body, and none of an interim response's fields. A 103's fields "do not replace the
    // header fields on the final response" (RFC 8297 §2), so its Link mustn't show up there.
    //
    // 101 (Switching Protocols) is left out: it isn't an interim response before a final HTTP/1.1
    // one. After it the connection speaks the protocol its Upgrade field names, and the answer to
    // the request comes in that protocol (RFC 9110 §7.8), not as another HTTP/1.1 response.
    // AsyncHTTPClient takes a 101 as the response and closes the connection after it.
    static let interimResponses: [[String]] = [
        ["HTTP/1.1 103 Early Hints\r\nLink: </style.css>; rel=preload; as=style\r\n\r\n"],
        ["HTTP/1.1 100 Continue\r\n\r\n", "HTTP/1.1 103 Early Hints\r\nLink: </style.css>; rel=preload; as=style\r\n\r\n"],
        // A code no registry names, so no client could expect it.
        ["HTTP/1.1 150 Unassigned\r\nX-Interim: yes\r\n\r\n"],
    ]

    @Test("One or more 1xx responses before the final one are read and passed over: the caller gets the final response's status, fields and body (RFC 9110 §15.2)", arguments: interimResponses, [false, true])
    func interimResponsesPassedOver(interims: [String], streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let link = try #require(HTTPField.Name("Link"))
                    let interim = try #require(HTTPField.Name("X-Interim"))
                    let final = try #require(HTTPField.Name("X-Final"))
                    let expectedStatus: HTTPResponse.Status = .ok
                    let expectedFinal: String = "yes"
                    let expectedBody = Data(#"{"name":"Ada"}"#.utf8)
                    let finalResponse = Data("HTTP/1.1 200 OK\r\nX-Final: yes\r\nContent-Length: \(expectedBody.count)\r\n\r\n".utf8) + expectedBody
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task {
                        guard streamed else {
                            let answer = try await sut.get(url).execute()
                            return (response: answer.response, body: answer.data)
                        }
                        return try await sut.streamRequest(url) { streamed in
                            var body = Data()
                            for try await chunk in streamed.body {
                                body.append(contentsOf: chunk)
                            }
                            return (response: streamed.response, body: body)
                        }
                        .execute()
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    for response in interims {
                        try await connection.writeUnencoded(Data(response.utf8))
                    }
                    try await connection.writeUnencoded(finalResponse)
                    let actual = try await sending.value

                    #expect(actual.response.status == expectedStatus)
                    #expect(actual.response.headerFields[final] == expectedFinal)
                    #expect(actual.response.headerFields[link] == nil)
                    #expect(actual.response.headerFields[interim] == nil)
                    #expect(actual.body == expectedBody)
                }
            }
        }
    }

    // RFC 9110 §15.4: "A client SHOULD detect and intervene in cyclical redirections (i.e.,
    // "infinite" redirection loops)." The transport follows at most the configuration's
    // `maximumRedirects` and throws TransportFailure.other at the redirect past it, so a cycle of
    // any length ends after one request more than the limit. Each redirect carries
    // `Connection: close`, so the next request comes on a connection the test accepts; were one
    // more request sent, nothing would answer it, and the test would fail on its time limit.
    @Test("A redirect cycle ends at the redirect limit: 3 redirects followed, then transportFailed(.other) at the fourth (RFC 9110 §15.4)", arguments: [
        ["/a", "/b"],
        ["/a", "/b", "/c"],
    ], [false, true])
    func redirectCycleEndsAtLimit(cycle: [String], streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let requested = try #require(cycle.first)
                    let url = try #require(server.url(requested))
                    let maximumRedirects: Int = 3
                    let expected = TransportFailure.other
                    let expectedTargets = (0 ... maximumRedirects).map { cycle[$0 % cycle.count] }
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
                    for index in expectedTargets.indices {
                        let connection = try await server.accept()
                        actualTargets.append(try await connection.receiveRequest().head.uri)
                        let location = cycle[(index + 1) % cycle.count]
                        try await connection.respond(status: .found, headers: ["Location": location, "Connection": "close"])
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

    // The default limit is the Fetch standard's 20, so a cycle ends after 21 requests, as it does
    // over URLSession.
    @Test("With the default redirect limit, a redirect cycle ends after 21 requests with transportFailed(.other) (RFC 9110 §15.4)", arguments: [false, true])
    func redirectCycleEndsAtDefaultLimit(streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/a"))
                    let expected = TransportFailure.other
                    let expectedTargets: [String] = (0 ..< 21).map { $0.isMultiple(of: 2) ? "/a" : "/b" }
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task {
                        if streamed {
                            _ = try await sut.streamRequest(url) { $0.response.status }.execute()
                        } else {
                            _ = try await sut.get(url).execute()
                        }
                    }
                    var actualTargets: [String] = []
                    for _ in expectedTargets {
                        let connection = try await server.accept()
                        let target = try await connection.receiveRequest().head.uri
                        actualTargets.append(target)
                        let location = target == "/a" ? "/b" : "/a"
                        try await connection.respond(status: .found, headers: ["Location": location, "Connection": "close"])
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

    @Test("A request URL's userinfo is sent in neither the request target nor any field, and the request is answered (RFC 9110 §4.2.4)")
    func userinfoNeverSent() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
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

    // RFC 3986 §2.4: "Implementations must not percent-encode or decode the same string more than
    // once, as decoding an already decoded string might lead to misinterpreting a percent data
    // octet as the beginning of a percent-encoding, or vice versa in the case of percent-encoding
    // an already percent-encoded string." §7.2: "When a URI contains percent-encoded octets that
    // match the delimiters for a given resolution or dereference protocol (for example, CR and LF
    // characters for the TELNET protocol), these percent-encodings must not be decoded before
    // transmission across that protocol." The request goes through the client, so its URL is
    // resolved against the base (when relative), made into an HTTPRequest by swift-http-types'
    // `HTTPRequest(url:)` and handed to AsyncHTTPClient, and the server reads the request line's
    // target as it came over the socket. `%2F` decoded would split a segment, `%25` decoded would
    // start a triplet of its own, `%20` decoded would end the target, and `%0D%0A` decoded would
    // end the request line; `%` encoded again would read `%252F`.
    @Test("A request URL's percent-encoded octets (%2F, %25, %20, %0D%0A) reach the server as written, in the path and the query, whether the URL is absolute or relative to the base (RFC 3986 §2.4, §7.2)", arguments: [false, true])
    func percentEncodedOctetsSentAsWritten(relative: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let expectedTarget: String = relative ? "/v1/a%2Fb/c%25d/e%20f?q=%0D%0A%2F%25" : "/a%2Fb/c%25d/e%20f?q=%0D%0A%2F%25"
                    let baseURL = try #require(server.url("/v1/"))
                    let url = try #require(relative ? URL(string: "a%2Fb/c%25d/e%20f?q=%0D%0A%2F%25") : server.url(expectedTarget))
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, httpClient: httpClient))

                    let sending = Task { try await sut.get(url).execute() }
                    let connection = try await server.accept()
                    let actual = try await connection.receiveRequest()
                    try await connection.respond()
                    _ = try await sending.value

                    #expect(actual.head.uri == expectedTarget)
                }
            }
        }
    }

    @Test("A request whose target URI is 8000 octets is sent whole and answered (RFC 9110 §4.1)")
    func eightThousandOctetURIAnswered() async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let expectedLength: Int = 8000
                    let root = try #require(server.url("/"))
                    let expectedTarget = "/" + String(repeating: "a", count: expectedLength - root.absoluteString.utf8.count)
                    let url = try #require(server.url(expectedTarget))
                    try #require(url.absoluteString.utf8.count == expectedLength)
                    let expectedStatus: HTTPResponse.Status = .ok
                    let expectedBody = Data("answered".utf8)
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    let sut = Container.RESTServiceAsyncHTTPClientTransport()(httpClient, 20)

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
