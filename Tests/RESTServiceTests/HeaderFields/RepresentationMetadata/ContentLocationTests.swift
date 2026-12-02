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

@Suite("ContentLocation", .timeLimit(.minutes(1)))
struct ContentLocationTests {
    // MARK: Read from a response

    @Test("A PUT response's relative Content-Location resolves against the request's URL, and equals it for the resource's current representation (RFC 9110 §8.7)")
    func putResolvesAgainstRequestURL() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/v1/documents/7")
            let stubbed = StubbedResponse(status: .ok, headerFields: [.contentLocation: "7"])
            let session = URLSession.stubbed(NetworkStub(url, method: .put, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let output = try await sut.put(url, body: Data("{}".utf8)).execute()

            let actual = try output.response.headerFields.value(ContentLocation.self, context: output.url)
            #expect(actual?.url == url)
            #expect(actual?.reference == "7")
        }
    }

    @Test("A response without Content-Location reads as nil")
    func absentIsNil() throws {
        let base = #URL("https://example.com/a")
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(ContentLocation.self, context: base)

        #expect(actual == nil)
    }

    // MARK: Resolution

    @Test("An absolute-URI is its own URL, whatever the target URI", arguments: [
        "https://other.example.com/x", "http://a/b?c", "urn:isbn:0451450523", "mailto:someone@example.com", "HTTPS://Example.COM/A",
    ])
    func absoluteURI(reference: String) throws {
        let base = #URL("https://example.com/docs/guide?lang=en")
        let expected: String = reference

        let actual = try ContentLocation(reference, context: base)

        #expect(actual.url.absoluteString == expected)
        #expect(actual.reference == reference)
    }

    @Test("A partial-URI resolves against the target URI as RFC 3986 §5.2 says (RFC 9110 §8.7)", arguments: [
        ("//cdn.example.com/a", "https://cdn.example.com/a"),
        ("/guide.en.html", "https://www.example.org/guide.en.html"),
        ("guide.en", "https://www.example.org/docs/guide.en"),
        ("../index", "https://www.example.org/index"),
        ("?lang=fr", "https://www.example.org/docs/guide?lang=fr"),
        ("./a?b=c", "https://www.example.org/docs/a?b=c"),
        ("", "https://www.example.org/docs/guide?lang=en"),
    ])
    func partialURI(reference: String, expectedURL: String) throws {
        let base = #URL("https://www.example.org/docs/guide?lang=en")
        let expected = try #require(URL(string: expectedURL))

        let actual = try ContentLocation(reference, context: base)

        #expect(actual.url == expected)
        #expect(actual.reference == reference)
    }

    @Test("A partial-URI doesn't take the target URI's fragment, and an empty one is the target URI without it")
    func targetFragmentDropped() throws {
        let base = #URL("https://example.com/a/b?q=1#top")
        let expectedEmpty = #URL("https://example.com/a/b?q=1")
        let expectedRelative = #URL("https://example.com/a/c")

        let actualEmpty = try ContentLocation("", context: base)
        let actualRelative = try ContentLocation("c", context: base)

        #expect(actualEmpty.url == expectedEmpty)
        #expect(actualRelative.url == expectedRelative)
    }

    @Test("Spaces and tabs around the value are ignored, and the reference is kept without them")
    func surroundingWhitespaceIgnored() throws {
        let base = #URL("https://example.com/a/")
        let expected = #URL("https://example.com/a/b")

        let actual = try ContentLocation(" \tb\t ", context: base)

        #expect(actual.url == expected)
        #expect(actual.reference == "b")
    }

    @Test("An absolute-URI of 8000 octets reads whole, as RFC 9110 §4.1 recommends a recipient support")
    func eightThousandOctets() throws {
        let base = #URL("https://example.com/")
        let prefix: String = "https://example.com/"
        let expectedLength: Int = 8000
        let expected = prefix + String(repeating: "a", count: expectedLength - prefix.utf8.count)

        let actual = try ContentLocation(expected, context: base)

        #expect(actual.url.absoluteString == expected)
        #expect(actual.reference.utf8.count == expectedLength)
    }

    // MARK: Errors

    @Test("A reference with a fragment throws MalformedRepresentationMetadata: neither absolute-URI nor partial-URI has one (RFC 9110 §4.1, §8.7)", arguments: [
        "#", "#section", "/a#b", "?q#f", "https://example.com/a#b", "//h/#", "urn:x#y",
    ])
    func fragmentThrows(fieldValue: String) {
        let base = #URL("https://example.com/")

        #expect(throws: MalformedRepresentationMetadata()) { try ContentLocation(fieldValue, context: base) }
    }

    @Test("A value that is not one absolute-URI or partial-URI throws MalformedRepresentationMetadata", arguments: [
        "a b", "/a, /b", "<https://example.com/>", "\"/a\"", "/caf\u{E9}", "/a%zz", "/a%2", ":x", "1a:b", "/a\\b", "/{x}", "/a|b",
        "/a^b", "/a`b", "/a\u{01}b", "//[;1::2]/",
    ])
    func malformedThrows(fieldValue: String) {
        let base = #URL("https://example.com/")

        #expect(throws: MalformedRepresentationMetadata()) { try ContentLocation(fieldValue, context: base) }
    }

    @Test("A reference giving an http or https URL a userinfo throws MalformedRepresentationMetadata, as RFC 9110 §4.2.4 makes it an error", arguments: [
        "https://bank.example@evil.example/", "//user:pass@example.com/", "HTTP://u@example.com/",
    ])
    func userinfoThrows(fieldValue: String) {
        let base = #URL("https://example.com/")

        #expect(throws: MalformedRepresentationMetadata()) { try ContentLocation(fieldValue, context: base) }
    }

    @Test("An http or https reference with an empty host throws MalformedRepresentationMetadata (RFC 9110 §4.2.1, §4.2.2)", arguments: [
        "http:///a", "https://", "//", "https:a",
    ])
    func emptyHostThrows(fieldValue: String) {
        let base = #URL("https://example.com/")

        #expect(throws: MalformedRepresentationMetadata()) { try ContentLocation(fieldValue, context: base) }
    }

    @Test("A partial-URI against a target URI with no scheme throws MalformedRepresentationMetadata")
    func relativeAgainstRelativeBaseThrows() {
        let base = #URL("a/b")

        #expect(throws: MalformedRepresentationMetadata()) { try ContentLocation("c", context: base) }
    }

    @Test("A Content-Location on two lines, joined with a comma, throws MalformedRepresentationMetadata")
    func twoLinesThrow() {
        let base = #URL("https://example.com/")
        var fields = HTTPFields()
        fields.append(HTTPField(name: .contentLocation, value: "/a"))
        fields.append(HTTPField(name: .contentLocation, value: "/b"))

        #expect(throws: MalformedRepresentationMetadata()) { try fields.value(ContentLocation.self, context: base) }
    }

    // MARK: Serializing

    @Test("A value serializes as the reference it was read from, and setValue sends that")
    func setValueSendsReference() throws {
        let base = #URL("https://example.com/a/")
        let sut = try ContentLocation("../b?c", context: base)
        let expected: String = "../b?c"
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(fields[.contentLocation] == expected)
        #expect(try fields.value(ContentLocation.self, context: base) == sut)
    }
}
