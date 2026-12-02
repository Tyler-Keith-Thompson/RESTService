import Foundation
import HTTPTypes
import RESTService
import Testing
import URLMacro

@Suite("Referer")
struct RefererTests {
    @Test("RFC 9110 §10.1.3's example is its own URL, whatever the target URI")
    func rfcExample() throws {
        let target = #URL("https://other.example/page")
        let expected = #URL("http://www.example.org/hypertext/Overview.html")

        let actual = try Referer("http://www.example.org/hypertext/Overview.html", context: target)

        #expect(actual.url == expected)
        #expect(actual.reference == "http://www.example.org/hypertext/Overview.html")
    }

    @Test("A partial-URI resolves against the target URI, each form as RFC 3986 §5.2 says", arguments: [
        ("g", "http://a/b/c/g"), ("./g", "http://a/b/c/g"), ("../g", "http://a/b/g"), ("/g", "http://a/g"), ("//g", "http://g"),
        ("?y", "http://a/b/c/d;p?y"), ("g?y", "http://a/b/c/g?y"), ("", "http://a/b/c/d;p?q"), ("..", "http://a/b/"),
    ])
    func partialURI(reference: String, expected: String) throws {
        let target = #URL("http://a/b/c/d;p?q")

        let actual = try Referer(reference, context: target)

        #expect(actual.url.absoluteString == expected)
        #expect(actual.reference == reference)
    }

    @Test("about:blank, which RFC 9110 §10.1.3 has a user agent send for a target URI with no source, is its own URL")
    func aboutBlank() throws {
        let target = #URL("https://example.com/")
        let expected = #URL("about:blank")

        let actual = try Referer("about:blank", context: target)

        #expect(actual.url == expected)
    }

    @Test("Spaces and tabs around the value are ignored, and the reference is kept without them")
    func optionalWhitespace() throws {
        let target = #URL("https://example.com/a/")
        let expected = #URL("https://example.com/a/b")

        let actual = try Referer(" \tb\t ", context: target)

        #expect(actual.url == expected)
        #expect(actual.reference == "b")
    }

    @Test("A request's Referer reads through HTTPFields, and one without reads as nil")
    func readThroughFields() throws {
        let target = #URL("https://example.com/a/b")
        let fields: HTTPFields = [.referer: "/start"]
        let empty: HTTPFields = [.accept: "*/*"]
        let expected = #URL("https://example.com/start")

        let actual = try fields.value(Referer.self, context: target)

        #expect(actual?.url == expected)
        #expect(try empty.value(Referer.self, context: target) == nil)
    }

    @Test("The value is sent as the reference was written, and parses back to itself")
    func serializing() throws {
        let target = #URL("https://example.com/a/b")
        let sut = try Referer(" ../c?d ", context: target)
        let expected: String = "../c?d"
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(fields[.referer] == expected)
        #expect(try Referer(sut.fieldValue, context: target) == sut)
    }

    @Test("Referer reads each reference to the URL Content-Location reads it to", arguments: [
        "g", "/g", "//h/g", "?q", "", "https://example.org/x", "urn:isbn:0451450523", "%41",
    ])
    func agreesWithContentLocation(reference: String) throws {
        let target = #URL("https://example.com/a/b?c")
        let expected = try ContentLocation(reference, context: target)

        let actual = try Referer(reference, context: target)

        #expect(actual.url == expected.url)
        #expect(actual.reference == expected.reference)
    }

    @Test("A reference with a fragment throws MalformedContextField, as neither absolute-URI nor partial-URI has one (RFC 9110 §4.1)", arguments: [
        "#f", "g#f", "http://a/b#", "https://example.org/x#top",
    ])
    func fragment(reference: String) {
        let target = #URL("https://example.com/")

        #expect(throws: MalformedContextField()) { try Referer(reference, context: target) }
    }

    @Test("A reference with a userinfo throws MalformedContextField, whatever its scheme (RFC 9110 §10.1.3)", arguments: [
        "https://user@example.org/", "http://user:pass@example.org/", "ftp://user@example.org/f", "//user@example.org/x",
    ])
    func userinfo(reference: String) {
        let target = #URL("https://example.com/")

        #expect(throws: MalformedContextField()) { try Referer(reference, context: target) }
    }

    @Test("A userinfo in the target URI is the caller's, and a relative reference keeps it")
    func targetUserinfo() throws {
        let target = #URL("https://user@example.com/a/b")
        let expected = #URL("https://user@example.com/a/c")

        let actual = try Referer("c", context: target)

        #expect(actual.url == expected)
    }

    @Test("A value that isn't one absolute-URI or partial-URI throws MalformedContextField", arguments: [
        "a b", "http://a/ b", "\"g\"", "caf\u{E9}", "%4", "%zz", "a\u{01}", "http://a/, http://b/", ":x", "1a:b", "http:///a", "https://",
        "http://[::1/",
    ])
    func malformed(fieldValue: String) {
        let target = #URL("https://example.com/")

        #expect(throws: MalformedContextField()) { try Referer(fieldValue, context: target) }
    }

    @Test("A relative reference against a target URI without a scheme throws MalformedContextField")
    func relativeWithoutScheme() throws {
        let target = try #require(URL(string: "a/b"))

        #expect(throws: MalformedContextField()) { try Referer("c", context: target) }
    }
}
