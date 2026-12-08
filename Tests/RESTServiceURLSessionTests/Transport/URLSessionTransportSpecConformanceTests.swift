// RFC 9110 rules the client leaves to swift-http-types and Foundation, pinned over the URLSession
// transport: a field value never goes out holding CR, LF or NUL, nor reaches the caller holding
// one (§5.5), a request URL's userinfo is never sent (§4.2.4), a target URI of 8000 octets is
// sent and answered (§4.1), and, from RFC 3986 (§2.4, §7.2), a request URL's percent-encoded
// octets reach URLSession as written.
//
// The stubbed session's URLProtocol sees the URLRequest URLSession hands it, not the bytes on the
// wire: it sees the URL (and so the request target and the host Host is made from) and the header
// fields the request carries, but not the Host field or the request line URLSession writes from
// them. It records each request as an HTTPRequest, read back through HTTPTypesFoundation, so a
// field value it records has been through swift-http-types' legalizing once more; a raw CR the
// URLRequest held would read as SP there. What makes the field-value tests meaningful is that
// swift-http-types legalizes a value as the field is made (HTTPField.swift, HTTPFieldValue.swift
// in swift-http-types 1.8.0), before the request reaches the transport, so the URLRequest is
// built from a value that already holds SP; and a stub matches a request only when its URL is
// exactly the stub's, so an answer shows the URL URLSession was handed.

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

@Suite("URLSession transport: RFC 9110 rules left to swift-http-types and Foundation", .timeLimit(.minutes(1)))
struct URLSessionTransportSpecConformanceTests {
    @Test("A field value holding CR, LF or NUL is sent with each replaced by SP, so no field line is split or injected (RFC 9110 §5.5)", arguments: [
        ("a\rb", "a b"),
        ("a\nb", "a b"),
        ("a\u{0}b", "a b"),
        ("a\r\nX-Smuggled: yes", "a  X-Smuggled: yes"),
    ], [false, true])
    func controlCharactersNeverSentRaw(raw: (value: String, expected: String), lenient: Bool) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let name = try #require(HTTPField.Name("X-Injected"))
            let smuggled = try #require(HTTPField.Name("X-Smuggled"))
            // Both spellings that take a value as it comes: `value:` legalizes every control
            // character but HTAB, `lenientValue:` only CR, LF and NUL.
            let field = lenient ? HTTPField(name: name, lenientValue: Array(raw.value.utf8)) : HTTPField(name: name, value: raw.value)
            let expectedValue: String = raw.expected
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            _ = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users", headerFields: HTTPFields([field])), body: nil)

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[values: name] == [expectedValue])
            #expect(actual.headerFields[smuggled] == nil)
        }
    }

    // The recipient's half of §5.5: "a recipient of CR, LF, or NUL within a field value MUST
    // either reject the message or replace each of those characters with SP before further
    // processing or forwarding of that message." The stub hands URLSession an HTTPURLResponse
    // made from the raw value, which no HTTPFields can hold. The transport reads every response,
    // a streamed one's head included, through HTTPTypesFoundation's `httpResponse`, which makes
    // each field with `HTTPField(name:isoLatin1Value:)`, and on Linux remakes each with
    // `HTTPField(name:value:)` from the value's UTF-8. Both legalize the value through
    // `HTTPField.Value(legalize:)`, replacing each CR, LF and NUL with SP. A CR LF followed by SP or HTAB is obs-fold, which RFC 9112 §5.2 has
    // a user agent replace "with one or more SP octets"; legalizing leaves the HTAB, which
    // field-content allows.
    //
    // What reaches the transport differs by platform. swift-corelibs-foundation keeps every value
    // as given (HTTPURLResponse's `sanitize(headerFields:)` only canonicalizes names), so each is
    // legalized. Apple's HTTPURLResponse initializer leaves out any field whose value holds a CR
    // or LF that isn't obs-fold (seen on macOS 27), so those fields never reach the transport,
    // and the caller sees no value at all; only NUL and obs-fold reach it raw. On a real
    // exchange Apple's URLSession builds the response from the wire itself; whatever it keeps,
    // the transport's reading replaces.
    #if canImport(Darwin)
    static let receivedValues: [(value: String, expected: [String])] = [
        ("a\rb", []),
        ("a\nb", []),
        ("a\u{0}b", ["a b"]),
        ("a\r\nX-Smuggled: yes", []),
        ("a\r\n b", ["a   b"]),
        ("a\r\n\tb", ["a  \tb"]),
    ]
    #else
    static let receivedValues: [(value: String, expected: [String])] = [
        ("a\rb", ["a b"]),
        ("a\nb", ["a b"]),
        ("a\u{0}b", ["a b"]),
        ("a\r\nX-Smuggled: yes", ["a  X-Smuggled: yes"]),
        ("a\r\n b", ["a   b"]),
        ("a\r\n\tb", ["a  \tb"]),
    ]
    #endif

    @Test("A response field value holding CR, LF or NUL reaches the caller with each replaced by SP, or not at all, and injects no field (RFC 9110 §5.5)", arguments: receivedValues, [false, true])
    func controlCharactersNeverReceivedRaw(raw: (value: String, expected: [String]), streamed: Bool) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let name = try #require(HTTPField.Name("X-Injected"))
            let smuggled = try #require(HTTPField.Name("X-Smuggled"))
            let expectedValues: [String] = raw.expected
            let expectedBody = Data("answered".utf8)
            let session = URLSession.stubbed(NetworkStub(url, respondWithRawHeaderFields: ["X-Injected": raw.value], body: expectedBody))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let actual: (response: HTTPResponse, body: Data)
            if streamed {
                let answer = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
                var body = Data()
                for try await chunk in answer.body {
                    body.append(contentsOf: chunk)
                }
                actual = (answer.response, body)
            } else {
                let answer = try await sut.send(HTTPRequest(method: .get, url: url), body: nil)
                actual = (answer.response, answer.data)
            }

            let controlCharacters = actual.response.headerFields.filter { $0.value.utf8.contains { [0x0D, 0x0A, 0x00].contains($0) } }
            #expect(actual.response.headerFields[values: name] == expectedValues)
            #expect(actual.response.headerFields[smuggled] == nil)
            #expect(controlCharacters.isEmpty)
            #expect(actual.body == expectedBody)
        }
    }

    // RFC 9110 §5.5: "A recipient SHOULD treat other allowed octets in field content (i.e.,
    // obs-text) as opaque data." What reaches HTTPFields depends on the text URLSession makes of
    // the bytes on the wire, which a stub can't show: the stub hands URLSession that text. A
    // loopback check (a server writing raw field bytes to a data task) showed what each stack
    // makes of them:
    // - Apple's URLSession (macOS 27.0.1) reads every value as ISO-8859-1, so `caf` E9 reports
    //   as `caf\u{E9}`, `caf` C3 A9 as `caf\u{C3}\u{A9}`, and F0 9F 98 80 as four scalars
    //   U+00F0 to U+0080. Two lines of one field reach the transport joined with a comma and a
    //   space.
    // - swift-corelibs-foundation 6.4.3 (Linux) reads each field line as UTF-8
    //   (`String(data:encoding: .utf8)` in Message.swift's `byAppending(headerLine:)`) and abandons
    //   the transfer when one isn't, so a response holding `caf` E9 fails as URLError code -1,
    //   which the caller gets as TransportFailure.other, and no value reaches the transport. A
    //   value that is UTF-8 reports as the text it spells: `caf` C3 A9 as `caf\u{E9}`, and
    //   F0 9F 98 80 as U+1F600.
    // So the transport reads each value back as the platform's stack wrote it: as ISO-8859-1 on
    // Apple platforms, through HTTPTypesFoundation's `httpResponse` (each scalar up to U+00FF the
    // byte of the same number, HTTPTypes+ISOLatin1.swift in swift-http-types 1.8.0), and as UTF-8
    // on Linux. Either way each value holds the bytes the server sent. HTTPField's `value` decodes
    // them as UTF-8, reading each byte that isn't part of UTF-8 as U+FFFD;
    // `withUnsafeBytesOfValue` has the bytes themselves. The stub's text below is what each stack
    // reports for the wire bytes in its comment.
    #if canImport(Darwin)
    static let obsTextValues: [(reported: String, expectedBytes: [UInt8], expectedValue: String)] = [
        // `caf` E9.
        ("caf\u{E9}", [0x63, 0x61, 0x66, 0xE9], "caf\u{FFFD}"),
        // `"caf` E9 `"`.
        ("\"caf\u{E9}\"", [0x22, 0x63, 0x61, 0x66, 0xE9, 0x22], "\"caf\u{FFFD}\""),
        // `caf` C3 A9.
        ("caf\u{C3}\u{A9}", [0x63, 0x61, 0x66, 0xC3, 0xA9], "caf\u{E9}"),
        // `a` F0 9F 98 80 `b`.
        ("a\u{F0}\u{9F}\u{98}\u{80}b", [0x61, 0xF0, 0x9F, 0x98, 0x80, 0x62], "a\u{1F600}b"),
    ]

    @Test("On Apple platforms a response field value reaches HTTPFields as the ISO-8859-1 bytes of the text URLSession reports for it, and HTTPField.value reads a byte that isn't UTF-8 as U+FFFD (RFC 9110 §5.5)", arguments: obsTextValues, [false, true])
    func obsTextReceivedAsISOLatin1(field: (reported: String, expectedBytes: [UInt8], expectedValue: String), streamed: Bool) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let name = try #require(HTTPField.Name("X-Test"))
            let expectedBytes: [[UInt8]] = [field.expectedBytes]
            let expectedValues: [String] = [field.expectedValue]
            let session = URLSession.stubbed(NetworkStub(url, respondWithRawHeaderFields: ["X-Test": field.reported], body: Data("answered".utf8)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let actual: HTTPResponse
            if streamed {
                let answer = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
                for try await _ in answer.body {}
                actual = answer.response
            } else {
                actual = try await sut.send(HTTPRequest(method: .get, url: url), body: nil).response
            }

            #expect(actual.headerFields[fields: name].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
            #expect(actual.headerFields[values: name] == expectedValues)
        }
    }
    #else
    static let obsTextValues: [(reported: String, expectedBytes: [UInt8], expectedValue: String)] = [
        // `caf` C3 A9.
        ("caf\u{E9}", [0x63, 0x61, 0x66, 0xC3, 0xA9], "caf\u{E9}"),
        // `"caf` C3 A9 `"`.
        ("\"caf\u{E9}\"", [0x22, 0x63, 0x61, 0x66, 0xC3, 0xA9, 0x22], "\"caf\u{E9}\""),
        // `a` F0 9F 98 80 `b`.
        ("a\u{1F600}b", [0x61, 0xF0, 0x9F, 0x98, 0x80, 0x62], "a\u{1F600}b"),
    ]

    @Test("On Linux a response field value reaches HTTPFields as the UTF-8 bytes of the text URLSession reports for it, so a UTF-8 value arrives intact (RFC 9110 §5.5)", arguments: obsTextValues, [false, true])
    func obsTextReceivedAsUTF8(field: (reported: String, expectedBytes: [UInt8], expectedValue: String), streamed: Bool) async throws {
        try await withTestContainer {
            let url = #URL("https://example.com/users")
            let name = try #require(HTTPField.Name("X-Test"))
            let expectedBytes: [[UInt8]] = [field.expectedBytes]
            let expectedValues: [String] = [field.expectedValue]
            let session = URLSession.stubbed(NetworkStub(url, respondWithRawHeaderFields: ["X-Test": field.reported], body: Data("answered".utf8)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let actual: HTTPResponse
            if streamed {
                let answer = try await sut.stream(HTTPRequest(method: .get, url: url), body: nil)
                for try await _ in answer.body {}
                actual = answer.response
            } else {
                actual = try await sut.send(HTTPRequest(method: .get, url: url), body: nil).response
            }

            #expect(actual.headerFields[fields: name].map { $0.withUnsafeBytesOfValue { Array($0) } } == expectedBytes)
            #expect(actual.headerFields[values: name] == expectedValues)
        }
    }
    #endif

    // RFC 9110 §15.2: "A client MUST be able to parse one or more 1xx responses received prior
    // to a final response, even if the client does not expect one. A user agent MAY ignore
    // unexpected 1xx responses." Over URLSession no test here can show it. The HTTP stack reads
    // and passes over interim responses before a URLProtocol client hears of any response, and
    // the stubbed session replaces that stack with StubURLProtocol, which reports a whole answer
    // in one `urlProtocol(_:didReceive:cacheStoragePolicy:)`. A stub that reports a bare 1xx
    // shows only that URLSession hands on whatever its protocol reports: the caller gets that
    // 1xx as the answer, which no HTTP stack would deliver. So that isn't pinned. A loopback
    // check (a server writing 100, 103 with a Link field and an unassigned 150, each in its own
    // write, then a 200) showed both stacks pass over all three: Apple's URLSession on macOS 27,
    // for `data(from:)` and `bytes(from:)`, and swift-corelibs-foundation 6.4.3 on Linux, for a
    // completion-handler data task with a task delegate, as the transport sends there. Each
    // handed on only the 200, its fields and its body. AsyncHTTPClientTransportSpecConformanceTests
    // pins the same rule over a server in the test's process.

    @Test("A request URL's userinfo is sent in neither the request target nor any field, and the request is answered (RFC 9110 §4.2.4)")
    func userinfoNeverSent() async throws {
        try await withTestContainer {
            let url = #URL("https://user:pass@example.com/users?page=2")
            // The stub answers only a request for exactly this URL, so an answer shows URLSession
            // was handed no userinfo, from which it would make the request target and Host.
            let expectedURL = #URL("https://example.com/users?page=2")
            let expectedAuthority: String = "example.com"
            let expectedPath: String = "/users?page=2"
            let session = URLSession.stubbed(NetworkStub(expectedURL, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let answer = try await sut.get(url).execute()

            let actual = try #require(session.receivedRequests.first)
            let userinfoFields = actual.headerFields.filter { $0.value.contains("user:pass") }
            #expect(answer.url == expectedURL)
            #expect(actual.authority == expectedAuthority)
            #expect(actual.path == expectedPath)
            #expect(actual.headerFields[.authorization] == nil)
            #expect(userinfoFields.isEmpty)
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
    // `HTTPRequest(url:)`, and turned back into a URLRequest by the transport. This pins the URL
    // URLSession is handed, from which it writes the request target, not the bytes on the wire.
    @Test("A request URL's percent-encoded octets (%2F, %25, %20, %0D%0A) reach URLSession as written, in the path and the query, whether the URL is absolute or relative to the base (RFC 3986 §2.4, §7.2)", arguments: [
        (url: "https://api.example.com/a%2Fb/c%25d/e%20f?q=%0D%0A%2F%25", expectedURL: "https://api.example.com/a%2Fb/c%25d/e%20f?q=%0D%0A%2F%25", expectedPath: "/a%2Fb/c%25d/e%20f"),
        (url: "a%2Fb/c%25d/e%20f?q=%0D%0A%2F%25", expectedURL: "https://api.example.com/v1/a%2Fb/c%25d/e%20f?q=%0D%0A%2F%25", expectedPath: "/v1/a%2Fb/c%25d/e%20f"),
    ])
    func percentEncodedOctetsSentAsWritten(request: (url: String, expectedURL: String, expectedPath: String)) async throws {
        try await withTestContainer {
            let baseURL = #URL("https://api.example.com/v1/")
            let url = try #require(URL(string: request.url))
            let expectedURL = try #require(URL(string: request.expectedURL))
            let expectedAbsoluteString: String = request.expectedURL
            let expectedPath: String = request.expectedPath
            let expectedQuery: String = "q=%0D%0A%2F%25"
            let session = URLSession.stubbed(NetworkStub(expectedURL, respond: StubbedResponse()))
            Container.RESTServiceURLSessionTransport.useProduction()
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            let sut = Container.RESTService(RESTServiceConfiguration(baseURL: baseURL, session: session))

            _ = try await sut.get(url).execute()

            let actual = try #require(session.receivedURLRequests.first?.url)
            let components = try #require(URLComponents(url: actual, resolvingAgainstBaseURL: false))
            #expect(actual.absoluteString == expectedAbsoluteString)
            #expect(components.percentEncodedPath == expectedPath)
            #expect(components.percentEncodedQuery == expectedQuery)
        }
    }

    @Test("A request whose target URI is 8000 octets is sent whole and answered (RFC 9110 §4.1)")
    func eightThousandOctetURIAnswered() async throws {
        try await withTestContainer {
            let prefix: String = "https://example.com/"
            let expectedLength: Int = 8000
            let expectedPath = "/" + String(repeating: "a", count: expectedLength - prefix.utf8.count)
            let url = try #require(URL(string: "https://example.com\(expectedPath)"))
            try #require(url.absoluteString.utf8.count == expectedLength)
            let expectedStatus: HTTPResponse.Status = .ok
            let expectedBody = Data("answered".utf8)
            let session = URLSession.stubbed(NetworkStub(url, respond: StubbedResponse(body: expectedBody)))
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTServiceURLSessionTransport()(session)

            let actual = try await sut.send(HTTPRequest(method: .get, url: url), body: nil)

            #expect(actual.response.status == expectedStatus)
            #expect(actual.data == expectedBody)
            #expect(session.receivedRequests.first?.path == expectedPath)
        }
    }
}
