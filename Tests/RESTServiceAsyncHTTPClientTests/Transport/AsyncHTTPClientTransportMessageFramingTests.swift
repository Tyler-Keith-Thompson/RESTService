// RFC 9112 rules on reading a response's head and framing that a caller can see, pinned over the
// AsyncHTTPClient transport against an HTTP1TestServer: a whitespace-preceded line after the
// status-line is never read as a field (§2.2), a response with an invalid Content-Length is
// discarded and its connection closed (§6.3, rule 5), and the reason phrase changes nothing (§4).
//
// The server writes each response's bytes itself with `writeUnencoded(_:)`, past NIO's encoder,
// which would frame a response only one way. AsyncHTTPClient reads the head with NIO's HTTP/1.1
// parser (llhttp, with no lenient flag set).

import AsyncHTTPClient
import DependencyInjection
import Foundation
import HTTPTypes
import Logging
// AsyncHTTPClient has an HTTPClientError of its own, so RESTService's 4xx error is named through
// HTTPErrors, the module RESTService re-exports it from.
import RESTServiceAsyncHTTPClient
import Testing

@Suite("AsyncHTTPClient transport: RFC 9112 message parsing and framing", .timeLimit(.minutes(1)))
struct AsyncHTTPClientTransportMessageFramingTests {
    // RFC 9112 §2.2: "A recipient that receives whitespace between the start-line and the first
    // header field MUST either reject the message as invalid or consume each whitespace-preceded
    // line without further processing of it". llhttp takes the first option: a line that starts
    // with SP or HTAB where a field name should start is an error, so the message is rejected and
    // the caller gets `other`, a response the transport couldn't read. Either way, X-Bad never
    // reaches the caller as a field.
    @Test("A whitespace-preceded line between the status-line and the first field is rejected: the caller gets TransportFailure.other, never the line as a field (RFC 9112 §2.2)", arguments: [
        " X-Bad: 1\r\n",
        "\tX-Bad: 1\r\n",
        " X-Bad: 1\r\n\tX-Worse: 2\r\n",
    ], [false, true])
    func whitespaceAfterStatusLineRejected(lines: String, streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let response = Data("HTTP/1.1 200 OK\r\n\(lines)Content-Length: 8\r\n\r\nanswered".utf8)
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

    // RFC 9112 §6.3, rule 5: "If a message is received without Transfer-Encoding and with an
    // invalid Content-Length header field, then the message framing is invalid and the recipient
    // MUST treat it as an unrecoverable error", and "If it is in a response message received by a
    // user agent, the user agent MUST close the connection to the server and discard the received
    // response." llhttp refuses a Content-Length that isn't digits, one holding a comma, and a
    // second Content-Length line, so AsyncHTTPClient closes the connection and the caller gets
    // `other` and no response. Each response carries a 42-octet body, so a parser that read
    // either value would have a body to hand on.
    @Test("A response with an invalid Content-Length is discarded and its connection closed: the caller gets TransportFailure.other and no response (RFC 9112 §6.3)", arguments: [
        "Content-Length: abc\r\n",
        "Content-Length: 42, 43\r\n",
        "Content-Length: 42\r\nContent-Length: 43\r\n",
    ], [false, true])
    func invalidContentLengthDiscarded(fieldLines: String, streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let body = String(repeating: "a", count: 42)
                    let response = Data("HTTP/1.1 200 OK\r\n\(fieldLines)\r\n\(body)".utf8)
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
                    func receiveMore() async throws {
                        _ = try await connection.receive()
                    }
                    await #expect(throws: expected) { try await awaitAnswer() }
                    await #expect(throws: HTTP1TestServer.Closed.self) { try await receiveMore() }
                }
            }
        }
    }

    // RFC 9112 §6.3, rule 5 lets a list of identical values through: "unless the field value can
    // be successfully parsed as a comma-separated list (Section 5.6.1 of [HTTP]), all values in
    // the list are valid, and all values in the list are the same (in which case, the message is
    // processed with that single value used as the Content-Length field value)". RFC 9110 §8.6
    // makes that a recipient's choice: one "MAY either reject the message as invalid or replace
    // that invalid field value with a single instance of the decimal value". llhttp rejects it,
    // as a list on one line and as two lines alike, so the caller gets `other` and no response,
    // which is within what §8.6 permits.
    @Test("A Content-Length of the same value repeated, as a list or as two lines, is rejected and its connection closed: the caller gets TransportFailure.other, as RFC 9110 §8.6 permits (RFC 9112 §6.3)", arguments: [
        "Content-Length: 42, 42\r\n",
        "Content-Length: 42\r\nContent-Length: 42\r\n",
    ], [false, true])
    func repeatedContentLengthRejected(fieldLines: String, streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let body = String(repeating: "a", count: 42)
                    let response = Data("HTTP/1.1 200 OK\r\n\(fieldLines)\r\n\(body)".utf8)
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
                    func receiveMore() async throws {
                        _ = try await connection.receive()
                    }
                    await #expect(throws: expected) { try await awaitAnswer() }
                    await #expect(throws: HTTP1TestServer.Closed.self) { try await receiveMore() }
                }
            }
        }
    }

    // RFC 9112 §4: "A client SHOULD ignore the reason-phrase content because it is not a reliable
    // channel for information". The client classifies a response by its status code, and
    // swift-http-types compares statuses by code alone, so a reason phrase that names another
    // status, or none, changes nothing.
    @Test("A 200 whose reason phrase is another status's, or empty, succeeds with its body (RFC 9112 §4)", arguments: [
        "HTTP/1.1 200 Not Found\r\n",
        "HTTP/1.1 200 \r\n",
    ], [false, true])
    func successReasonPhraseIgnored(statusLine: String, streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expectedStatus: HTTPResponse.Status = .ok
                    let expectedBody = Data(#"{"name":"Ada"}"#.utf8)
                    let response = Data("\(statusLine)Content-Length: \(expectedBody.count)\r\n\r\n".utf8) + expectedBody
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
                    try await connection.writeUnencoded(response)
                    let actual = try await sending.value

                    #expect(actual.response.status == expectedStatus)
                    #expect(actual.body == expectedBody)
                }
            }
        }
    }

    @Test("A 404 whose reason phrase is OK throws HTTPClientError.notFound carrying the body (RFC 9112 §4)", arguments: [false, true])
    func clientErrorReasonPhraseIgnored(streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users/0"))
                    let expected = HTTPErrors.HTTPClientError.notFound
                    let expectedData = Data("missing".utf8)
                    let response = Data("HTTP/1.1 404 OK\r\nContent-Length: \(expectedData.count)\r\n\r\n".utf8) + expectedData
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task {
                        if streamed {
                            try await sut.streamRequest(url) { _ in }.execute()
                        } else {
                            _ = try await sut.get(url).execute()
                        }
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.writeUnencoded(response)

                    func awaitSending() async throws {
                        try await sending.value
                    }
                    let actual = await #expect(throws: HTTPErrors.HTTPClientError.self) { try await awaitSending() }
                    #expect(actual == expected)
                    #expect(actual?.data == expectedData)
                }
            }
        }
    }

    @Test("A 503 with an empty reason phrase throws HTTPServerError.serviceUnavailable carrying the body (RFC 9112 §4)", arguments: [false, true])
    func serverErrorEmptyReasonPhrase(streamed: Bool) async throws {
        try await withTestContainer {
            try await HTTP1TestServer.withServer { server in
                try await HTTPClient.withHTTPClient(eventLoopGroup: server.eventLoopGroup, configuration: HTTPClient.Configuration(redirectConfiguration: .disallow)) { httpClient in
                    let url = try #require(server.url("/users"))
                    let expected = HTTPServerError.serviceUnavailable
                    let expectedData = Data("busy".utf8)
                    let response = Data("HTTP/1.1 503 \r\nContent-Length: \(expectedData.count)\r\n\r\n".utf8) + expectedData
                    Container.RESTServiceAsyncHTTPClientTransport.useProduction()
                    Container.RESTService.useProduction()
                    Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
                    let sut = Container.RESTService(RESTServiceConfiguration(httpClient: httpClient))

                    let sending = Task {
                        if streamed {
                            try await sut.streamRequest(url) { _ in }.execute()
                        } else {
                            _ = try await sut.get(url).execute()
                        }
                    }
                    let connection = try await server.accept()
                    _ = try await connection.receiveRequest()
                    try await connection.writeUnencoded(response)

                    func awaitSending() async throws {
                        try await sending.value
                    }
                    let actual = await #expect(throws: HTTPServerError.self) { try await awaitSending() }
                    #expect(actual == expected)
                    #expect(actual?.data == expectedData)
                }
            }
        }
    }
}
