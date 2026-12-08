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

@Suite("Location", .timeLimit(.minutes(1)))
struct LocationTests {
    // MARK: Read from a response

    @Test("A 201's relative Location resolves against the request's URL")
    func createdResolvesAgainstRequestURL() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/v1/users")
            let expected = #URL("https://api.example.com/v1/users/42")
            let stubbed = StubbedResponse(status: .created, headerFields: [.location: "users/42"])
            let session = URLSession.stubbed(NetworkStub(url, method: .post, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.post(url, body: Data("{}".utf8)).execute().response

            let actual = try response.headerFields.value(Location.self, context: url)
            #expect(actual?.url == expected)
            #expect(actual?.reference == "users/42")
        }
    }

    @Test("A 3xx's Location resolves against the request's URL, each form of reference as RFC 3986 §5.2 says", arguments: [
        ("https://other.example.com/x", "https://other.example.com/x"),
        ("//cdn.example.com/a", "https://cdn.example.com/a"),
        ("/People.html#tim", "https://www.example.org/People.html#tim"),
        ("?page=2", "https://www.example.org/docs/guide?page=2"),
        ("#section", "https://www.example.org/docs/guide?lang=en#section"),
        ("../index", "https://www.example.org/index"),
        ("next", "https://www.example.org/docs/next"),
    ])
    func redirectionResolvesEveryForm(reference: String, expectedURL: String) async throws {
        try await withTestContainer {
            let url = #URL("https://www.example.org/docs/guide?lang=en")
            let expected = try #require(URL(string: expectedURL))
            let stubbed = StubbedResponse(status: .seeOther, headerFields: [.location: reference])
            // The stub answers with the 3xx rather than redirecting, so the session hands it back.
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.get(url).execute().response

            let actual = try response.headerFields.value(Location.self, context: url)?.url
            #expect(actual == expected)
        }
    }

    @Test("A response without a Location reads as nil")
    func absentIsNil() throws {
        let base = #URL("https://example.com/a")
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(Location.self, context: base)

        #expect(actual == nil)
    }

    // MARK: Resolution

    @Test("RFC 3986 §5.4.1's normal examples resolve as it gives them", arguments: [
        ("g:h", "g:h"), ("g", "http://a/b/c/g"), ("./g", "http://a/b/c/g"), ("g/", "http://a/b/c/g/"),
        ("/g", "http://a/g"), ("//g", "http://g"), ("?y", "http://a/b/c/d;p?y"), ("g?y", "http://a/b/c/g?y"),
        ("#s", "http://a/b/c/d;p?q#s"), ("g#s", "http://a/b/c/g#s"), ("g?y#s", "http://a/b/c/g?y#s"),
        (";x", "http://a/b/c/;x"), ("g;x", "http://a/b/c/g;x"), ("g;x?y#s", "http://a/b/c/g;x?y#s"),
        ("", "http://a/b/c/d;p?q"), (".", "http://a/b/c/"), ("./", "http://a/b/c/"), ("..", "http://a/b/"),
        ("../", "http://a/b/"), ("../g", "http://a/b/g"), ("../..", "http://a/"), ("../../", "http://a/"),
        ("../../g", "http://a/g"),
    ])
    func normalExamples(reference: String, expected: String) throws {
        let base = #URL("http://a/b/c/d;p?q")

        let actual = try Location(reference, context: base)

        #expect(actual.url.absoluteString == expected)
        #expect(actual.reference == reference)
    }

    @Test("RFC 3986 §5.4.2's abnormal examples resolve as it gives them", arguments: [
        ("../../../g", "http://a/g"), ("../../../../g", "http://a/g"), ("/./g", "http://a/g"), ("/../g", "http://a/g"),
        ("g.", "http://a/b/c/g."), (".g", "http://a/b/c/.g"), ("g..", "http://a/b/c/g.."), ("..g", "http://a/b/c/..g"),
        ("./../g", "http://a/b/g"), ("./g/.", "http://a/b/c/g/"), ("g/./h", "http://a/b/c/g/h"), ("g/../h", "http://a/b/c/h"),
        ("g;x=1/./y", "http://a/b/c/g;x=1/y"), ("g;x=1/../y", "http://a/b/c/y"), ("g?y/./x", "http://a/b/c/g?y/./x"),
        ("g?y/../x", "http://a/b/c/g?y/../x"), ("g#s/./x", "http://a/b/c/g#s/./x"), ("g#s/../x", "http://a/b/c/g#s/../x"),
        // §5.4.2's last example, `http:g`, is an http URI with no authority, which RFC 9110 §4.2.1
        // has a recipient reject; the empty-host test below reads it.
    ])
    func abnormalExamples(reference: String, expected: String) throws {
        let base = #URL("http://a/b/c/d;p?q")

        let actual = try Location(reference, context: base)

        #expect(actual.url.absoluteString == expected)
    }

    @Test("A reference with a scheme or an authority has its dot segments removed, as RFC 3986 §5.2.2 removes them from every reference", arguments: [
        ("http://h/a/../b", "http://h/b"), ("//h/a/./b/../c", "http://h/a/c"), ("https://h/../../x", "https://h/x"),
        ("http://h/a/.", "http://h/a/"), ("http://h/a/..", "http://h/"), ("//h/a/b/..?q#f", "http://h/a/?q#f"),
        ("http://h/a/..b/c./.d", "http://h/a/..b/c./.d"), ("http://h//a/../b", "http://h//b"),
    ])
    func dotSegmentsRemovedWithSchemeOrAuthority(reference: String, expected: String) throws {
        let base = #URL("http://a/b/c/d;p?q")

        let actual = try Location(reference, context: base)

        #expect(actual.url.absoluteString == expected)
    }

    @Test("An empty reference is the base URL without its fragment")
    func emptyReferenceIsBaseWithoutFragment() throws {
        let base = #URL("https://example.com/a/b?q=1#top")
        let expected = #URL("https://example.com/a/b?q=1")

        let actual = try Location("", context: base)

        #expect(actual.url == expected)
        #expect(actual.reference == "")
    }

    @Test("A relative reference doesn't take the base URL's fragment")
    func relativeDropsBaseFragment() throws {
        let base = #URL("https://example.com/a/b#top")
        let expected = #URL("https://example.com/a/c")

        let actual = try Location("c", context: base)

        #expect(actual.url == expected)
    }

    // RFC 3986 §4.2: "Such a segment must be preceded by a dot-segment (e.g., "./this:that") to
    // make a relative-path reference."
    @Test("./this:that is a relative-path reference, not a URI with the scheme this (RFC 3986 §4.2)")
    func dotSegmentBeforeColonIsRelativePath() throws {
        let base = #URL("http://a/b/c/d;p?q")
        let expected = "http://a/b/c/this:that"

        let actual = try Location("./this:that", context: base)

        #expect(actual.url.absoluteString == expected)
    }

    // RFC 4291 §2.2: "The "::" can also be used to compress leading or trailing zeros in an
    // address."
    @Test("An IPv6 literal whose trailing zeros are compressed to :: is the reference's host (RFC 4291 §2.2)")
    func ipv6LiteralEndingInDoubleColonIsHost() throws {
        let base = #URL("https://example.com/")
        let expectedURL = "https://[2001:db8::]/"
        let expectedHost = "2001:db8::"
        let brackets = CharacterSet(charactersIn: "[]")

        let actual = try Location("//[2001:db8::]/", context: base)

        #expect(actual.url.absoluteString == expectedURL)
        // Foundation may give an IP-literal's host with or without its brackets, so they are
        // left out of the comparison.
        #expect(actual.url.host(percentEncoded: true)?.trimmingCharacters(in: brackets) == expectedHost)
    }

    @Test("An absolute reference of 8000 octets reads whole, as RFC 9110 §4.1 recommends a recipient support")
    func eightThousandOctetReferenceReads() throws {
        let base = #URL("https://example.com/")
        let prefix: String = "https://example.com/"
        let expectedLength: Int = 8000
        let expected = prefix + String(repeating: "a", count: expectedLength - prefix.utf8.count)

        let actual = try Location(expected, context: base)

        #expect(actual.url.absoluteString == expected)
        #expect(actual.reference == expected)
    }

    @Test("Spaces and tabs around the value are ignored, and the reference is kept without them")
    func surroundingWhitespaceIgnored() throws {
        let base = #URL("https://example.com/a/")
        let expected = #URL("https://example.com/a/b")

        let actual = try Location(" \tb\t ", context: base)

        #expect(actual.url == expected)
        #expect(actual.reference == "b")
    }

    @Test("Percent-encoded octets and the characters RFC 3986 allows unescaped are kept as written")
    func percentEncodingKept() throws {
        let base = #URL("https://example.com/")
        let expected = "https://example.com/a%20b;c=d,e!$&'()*+@:~?x=%2F#f/?"

        let actual = try Location("/a%20b;c=d,e!$&'()*+@:~?x=%2F#f/?", context: base)

        #expect(actual.url.absoluteString == expected)
    }

    // MARK: Redirects

    @Test("A redirect without a fragment inherits the original reference's, as RFC 9110 §10.2.2's example has it")
    func redirectInheritsFragment() throws {
        let original = #URL("http://www.example.org/index.html#larry")
        let expected = #URL("http://www.example.net/index.html#larry")
        let sut = try Location("http://www.example.net/index.html", context: original)

        let actual = sut.redirectURL(inheritingFragmentOf: original)

        #expect(actual == expected)
    }

    @Test("A redirect with a fragment of its own keeps it")
    func redirectKeepsOwnFragment() throws {
        let original = #URL("http://www.example.org/~tim")
        let expected = #URL("http://www.example.org/People.html#tim")
        let sut = try Location("/People.html#tim", context: original)

        let actual = sut.redirectURL(inheritingFragmentOf: #URL("http://www.example.org/~tim#other"))

        #expect(actual == expected)
    }

    @Test("A redirect from a reference without a fragment is the resolved URL")
    func redirectWithoutAnyFragment() throws {
        let original = #URL("https://example.com/a")
        let expected = #URL("https://example.com/b")
        let sut = try Location("/b", context: original)

        let actual = sut.redirectURL(inheritingFragmentOf: original)

        #expect(actual == expected)
    }

    // MARK: Errors

    @Test("A value that is not one URI-reference throws MalformedLocation", arguments: [
        "a b", "/a, /b", "<https://example.com/>", "\"/a\"", "/caf\u{E9}", "/a%zz", "/a%2", ":x", "1a:b", "/a#b#c",
        "http://[::1/", "/a\\b", "/{x}", "/a|b", "/a^b", "/a`b", "/a\u{01}b",
        "//[;1::2:3]/", "//[v.x]/", "//[v1.]/", "//[1:2:3:4:5:6:7:8:9]/", "//[1::2::3]/", "//[::01.2.3.4]/", "//[12345::]/",
    ])
    func malformedThrows(fieldValue: String) throws {
        let base = #URL("https://example.com/")

        #expect(throws: MalformedLocation.self) { try Location(fieldValue, context: base) }
    }

    @Test("An IP-literal holding an IPv6 address or an IPvFuture is a host, as RFC 3986 §3.2.2 has it", arguments: [
        "//[::1]/a", "//[2001:db8::7]:8080/", "//[::ffff:192.0.2.1]/", "//[1:2:3:4:5:6:7:8]/", "//[::0db8]/", "//[::0.0.0.0]/", "//[v1.x:y]/", "//[VF.a~]/",
    ])
    func ipLiterals(reference: String) throws {
        let base = #URL("https://example.com/")
        let expected = "https:\(reference)"

        let actual = try Location(reference, context: base)

        #expect(actual.url.absoluteString == expected)
    }

    @Test("A reference giving an http or https URL a userinfo throws MalformedLocation, as RFC 9110 §4.2.4 makes it an error", arguments: [
        ("https://bank.example@evil.example/", "https://example.com/"),
        ("//user:pass@example.com/", "https://example.com/"),
        ("//@example.com/", "http://example.com/"),
        ("HTTP://u@example.com/", "ftp://example.com/"),
    ])
    func userinfoThrows(reference: String, baseURL: String) throws {
        let base = try #require(URL(string: baseURL))

        #expect(throws: MalformedLocation.self) { try Location(reference, context: base) }
    }

    @Test("An http or https reference with an empty host throws MalformedLocation, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it", arguments: [
        ("http:///a", "https://example.com/"),
        ("https://", "https://example.com/"),
        ("https:///path", "https://example.com/"),
        ("HTTPS://:443/a", "https://example.com/"),
        ("//", "https://example.com/"),
        ("///a", "http://example.com/"),
        ("https:a", "https://example.com/"),
        // RFC 3986 §5.4.2's `http:g`, against its examples' base.
        ("http:g", "http://a/b/c/d;p?q"),
    ])
    func emptyHostThrows(reference: String, baseURL: String) throws {
        let base = try #require(URL(string: baseURL))

        #expect(throws: MalformedLocation.self) { try Location(reference, context: base) }
    }

    @Test("A relative reference against an http or https base, and a URI of another scheme without a host, still read", arguments: [
        ("b", "https://example.com/a/", "https://example.com/a/b"),
        ("/b?c", "http://example.com/a", "http://example.com/b?c"),
        ("urn:isbn:0451450523", "https://example.com/", "urn:isbn:0451450523"),
        ("mailto:someone@example.com", "https://example.com/", "mailto:someone@example.com"),
        ("file:///etc/hosts", "https://example.com/", "file:///etc/hosts"),
    ])
    func hostlessElsewhereReads(reference: String, baseURL: String, expected: String) throws {
        let base = try #require(URL(string: baseURL))

        let actual = try Location(reference, context: base)

        #expect(actual.url.absoluteString == expected)
    }

    @Test("A userinfo is kept in another scheme's URL, and a relative reference keeps the base URL's")
    func userinfoElsewhereIsKept() throws {
        let base = #URL("https://user@example.com/a/")
        let expectedOther = #URL("ftp://user@files.example.com/x")
        let expectedRelative = #URL("https://user@example.com/a/b")

        let actualOther = try Location("ftp://user@files.example.com/x", context: base)
        let actualRelative = try Location("b", context: base)

        #expect(actualOther.url == expectedOther)
        #expect(actualRelative.url == expectedRelative)
    }

    @Test("A relative reference against a base URL with no scheme throws MalformedLocation")
    func relativeAgainstRelativeBaseThrows() throws {
        let base = #URL("a/b")

        #expect(throws: MalformedLocation.self) { try Location("c", context: base) }
    }

    @Test("A Location on two lines, joined with a comma, throws MalformedLocation")
    func twoLinesThrow() throws {
        let base = #URL("https://example.com/")
        var fields = HTTPFields()
        fields.append(HTTPField(name: .location, value: "/a"))
        fields.append(HTTPField(name: .location, value: "/b"))

        #expect(throws: MalformedLocation.self) { try fields.value(Location.self, context: base) }
    }

    // MARK: Serialization

    @Test("A value serializes as the reference it was read from, and setValue sends that")
    func setValueSendsReference() throws {
        let base = #URL("https://example.com/a/")
        let sut = try Location("../b?c#d", context: base)
        let expected = "../b?c#d"
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(fields[.location] == expected)
        #expect(try fields.value(Location.self, context: base) == sut)
    }
}
