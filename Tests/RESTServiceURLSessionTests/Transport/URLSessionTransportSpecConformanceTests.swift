// RFC 9110 rules the client leaves to swift-http-types and Foundation, pinned over the URLSession
// transport: a field value never goes out holding CR, LF or NUL (§5.5), a request URL's userinfo
// is never sent (§4.2.4), and a target URI of 8000 octets is sent and answered (§4.1).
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
            let sut = Container.RESTServiceURLSessionTransport(session)

            _ = try await sut.send(HTTPRequest(method: .get, scheme: "https", authority: "example.com", path: "/users", headerFields: HTTPFields([field])), body: nil)

            let actual = try #require(session.receivedRequests.first)
            #expect(actual.headerFields[values: name] == [expectedValue])
            #expect(actual.headerFields[smuggled] == nil)
        }
    }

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
            let sut = Container.RESTServiceURLSessionTransport(session)

            let actual = try await sut.send(HTTPRequest(method: .get, url: url), body: nil)

            #expect(actual.response.status == expectedStatus)
            #expect(actual.data == expectedBody)
            #expect(session.receivedRequests.first?.path == expectedPath)
        }
    }
}
