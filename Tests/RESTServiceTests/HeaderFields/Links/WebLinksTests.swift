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

@Suite("WebLinks", .timeLimit(.minutes(1)))
struct WebLinksTests {
    // MARK: Read from a response

    @Test("A Link with next and last entries gives both URLs by relation type, its relative targets resolved against the request's URL")
    func nextAndLastFromResponse() async throws {
        try await withTestContainer {
            let url = #URL("https://api.example.com/v1/repos?page=2")
            let expectedNext = #URL("https://api.example.com/v1/repos?page=3")
            let expectedLast = #URL("https://api.example.com/v1/repos?page=9")
            let fieldValue = #"<?page=3>; rel="next", </v1/repos?page=9>; rel="last""#
            let link = try #require(HTTPField.Name("Link"))
            let stubbed = StubbedResponse(headerFields: [link: fieldValue])
            let session = URLSession.stubbed(NetworkStub(url, respond: stubbed))
            Container.RESTService.useProduction()
            Container.RESTServiceLogger.register { Logger(label: "RESTService", factory: SwiftLogNoOpLogHandler.init) }
            Container.RESTServiceURLSessionTransport.useProduction()
            let sut = Container.RESTService(RESTServiceConfiguration(session: session))

            let response = try await sut.get(url).execute().response

            let actual = try #require(try response.headerFields.value(WebLinks.self, context: url))
            #expect(actual.url(for: .next) == expectedNext)
            #expect(actual.url(for: .last) == expectedLast)
            #expect(actual.url(for: .prev) == nil)
        }
    }

    @Test("A response without a Link reads as nil")
    func absentIsNil() throws {
        let base = #URL("https://example.com/a")
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(WebLinks.self, context: base)

        #expect(actual == nil)
    }

    // MARK: Relation types

    @Test("rel=\"next last\" gives one link with both relation types, found by either")
    func severalRelationTypes() throws {
        let base = #URL("https://example.com/items")
        let expected = #URL("https://example.com/items?page=2")
        let expectedTypes: [WebLink.RelationType] = [.next, .last]

        let actual = try WebLinks(#"<?page=2>; rel="next last""#, context: base)

        #expect(actual.links.count == 1)
        #expect(actual.links.first?.relationTypes == expectedTypes)
        #expect(actual.url(for: .next) == expected)
        #expect(actual.url(for: .last) == expected)
    }

    @Test("Relation types are separated by one or more spaces")
    func severalSpaces() throws {
        let base = #URL("https://example.com/")
        let expected: [WebLink.RelationType] = [.first, .prev]

        let actual = try WebLinks(#"</a>; rel="first   prev""#, context: base)

        #expect(actual.links.first?.relationTypes == expected)
    }

    @Test("The rel parameter's name and a registered relation type compare case-insensitively")
    func caseInsensitiveRel() throws {
        let base = #URL("https://example.com/")
        let expected = #URL("https://example.com/2")

        let actual = try WebLinks("</2>; REL=Next", context: base)

        #expect(actual.url(for: .next) == expected)
        #expect(actual.links.first?.relationTypes.first?.name == "next")
    }

    // RFC 8288 §3.3: reg-rel-type = LOALPHA *( LOALPHA / DIGIT / "." / "-" ). Appendix B.2 step
    // 17.1: "Case-normalise relation_type to lowercase."
    @Test("A registered relation type read in any case is sent in lowercase, the only case RFC 8288 §3.3's reg-rel-type allows")
    func registeredRelationTypeIsSentInLowercase() throws {
        let base = #URL("https://example.com/")
        let expected: String = #"</2>; rel="next prev.page-2""#

        let actual = try WebLinks("</2>; REL=\"Next PREV.Page-2\"", context: base).fieldValue

        #expect(actual == expected)
    }

    @Test("An extension relation type, a URI, is sent in the case it was read in")
    func extensionRelationTypeIsSentAsRead() throws {
        let base = #URL("https://example.com/")
        let expected: String = #"</2>; rel="https://Example.com/Rel/Owner""#

        let actual = try WebLinks(#"</2>; rel="https://Example.com/Rel/Owner""#, context: base).fieldValue

        #expect(actual == expected)
    }

    @Test("A registered relation type built in any case has its lowercase name and equals the static one")
    func relationTypeInitializerLowercasesRegisteredName() throws {
        let expectedName: String = "next"

        let actual = try WebLink.RelationType("NEXT")

        #expect(actual.name == expectedName)
        #expect(actual == .next)
    }

    @Test("An extension relation type is a URI, compared case-insensitively, as RFC 8288 §3.5's example has one")
    func extensionRelationType() throws {
        let base = #URL("http://example.com/a/b")
        let expected = #URL("http://example.com/")
        let relationType = try WebLink.RelationType("HTTP://EXAMPLE.NET/FOO")

        let actual = try WebLinks(#"</>; rel="http://example.net/foo""#, context: base)

        #expect(actual.url(for: relationType) == expected)
    }

    @Test("A registered and an extension relation type share one link, as RFC 8288 §3.5's example has them")
    func registeredAndExtension() throws {
        let base = #URL("http://example.org/x")
        let expected = try [WebLink.RelationType("start"), WebLink.RelationType("http://example.net/relation/other")]

        let actual = try WebLinks(#"<http://example.org/>; rel="start http://example.net/relation/other""#, context: base)

        #expect(actual.links.first?.relationTypes == expected)
    }

    @Test("A second rel in one link-value is ignored, as RFC 8288 §3.3 requires")
    func laterRelIgnored() throws {
        let base = #URL("https://example.com/")
        let expected = #URL("https://example.com/a")

        let actual = try WebLinks(#"</a>; rel=next; rel=last; rel="not_valid""#, context: base)

        #expect(actual.links.first?.relationTypes == [.next])
        #expect(actual.url(for: .last) == nil)
        #expect(actual.url(for: .next) == expected)
        #expect(actual.links.first?.targetAttributes.isEmpty == true)
    }

    @Test("Every link with a relation type is found, in order")
    func urlsInOrder() throws {
        let base = #URL("https://example.com/")
        let expected = [#URL("https://example.com/a"), #URL("https://example.com/c")]
        let alternate = try WebLink.RelationType("alternate")

        let actual = try WebLinks(#"</a>; rel=alternate, </b>; rel=next, </c>; rel="ALTERNATE""#, context: base)

        #expect(actual.urls(for: alternate) == expected)
    }

    @Test("A relation type is a registered name in any case, lowercased, or a URI, kept as written", arguments: [
        ("next", "next"), ("Next", "next"), ("A1.B-c", "a1.b-c"), ("z", "z"),
        ("urn:X", "urn:X"), ("https://Example.com/rel?a#b", "https://Example.com/rel?a#b"),
    ])
    func validRelationTypes(name: String, expected: String) throws {
        let actual = try WebLink.RelationType(name)

        #expect(actual.name == expected)
    }

    @Test("Anything else is not a relation type and throws MalformedWebLink", arguments: ["", "1next", "-a", "a_b", "a b", "a/b", "://x", "http://exa mple.com/", ".a"])
    func invalidRelationTypes(name: String) {
        #expect(throws: MalformedWebLink.self) { try WebLink.RelationType(name) }
    }

    @Test("Relation types are equal and hash alike in any case")
    func relationTypeEquality() throws {
        let lower = try WebLink.RelationType("next")
        let upper = try WebLink.RelationType("NEXT")

        #expect(lower == upper)
        #expect(lower.hashValue == upper.hashValue)
        #expect(lower == .next)
    }

    // MARK: Lists and quoting

    @Test("A comma inside a target or a quoted value doesn't separate links")
    func commasInsideDontSplit() throws {
        let base = #URL("https://example.com/")
        let expectedNext = #URL("https://example.com/a,b;c?x=1,2")
        let expectedLast = #URL("https://example.com/z")

        let actual = try WebLinks(#"</a,b;c?x=1,2>; rel=next; title="one, two; three", </z>; rel=last"#, context: base)

        #expect(actual.links.count == 2)
        #expect(actual.url(for: .next) == expectedNext)
        #expect(actual.url(for: .last) == expectedLast)
        #expect(actual.links.first?.title == "one, two; three")
    }

    @Test("Empty list elements and whitespace around them are skipped, as RFC 9110 §5.6.1.2 has a recipient do")
    func emptyElementsSkipped() throws {
        let base = #URL("https://example.com/")
        let expected = [#URL("https://example.com/a"), #URL("https://example.com/b")]

        let actual = try WebLinks(" , </a>;rel=next ,\t, </b> ;\trel = next ,", context: base)

        #expect(actual.urls(for: .next) == expected)
    }

    @Test("An empty value and one of commas alone are the empty list", arguments: ["", " ", ",", " , ,\t"])
    func emptyList(fieldValue: String) throws {
        let base = #URL("https://example.com/")

        let actual = try WebLinks(fieldValue, context: base)

        #expect(actual.links.isEmpty)
    }

    @Test("A Link on two lines reads as one list, as RFC 8288 §3.5's last example says")
    func twoLinesAreOneList() throws {
        let base = #URL("https://example.org/")
        let link = try #require(HTTPField.Name("Link"))
        var fields = HTTPFields()
        fields.append(HTTPField(name: link, value: #"<https://example.org/>; rel="start""#))
        fields.append(HTTPField(name: link, value: #"<https://example.org/index>; rel="index""#))
        let expected = try WebLinks(#"<https://example.org/>; rel="start", <https://example.org/index>; rel="index""#, context: base)

        let actual = try fields.value(WebLinks.self, context: base)

        #expect(actual == expected)
    }

    @Test("A quoted value's quoted-pairs read as the character after the backslash")
    func quotedPairs() throws {
        let base = #URL("https://example.com/")

        let actual = try WebLinks(#"</a>; rel=next; title="say \"hi\" \\ bye""#, context: base)

        #expect(actual.links.first?.title == #"say "hi" \ bye"#)
    }

    // MARK: Anchor

    @Test("An anchor sets the link's context, resolved against the base, and the lookup skips the link, as RFC 8288 §3.5's example has one")
    func anchorSetsContext() throws {
        let base = #URL("https://example.com/doc")
        let expectedTarget = #URL("https://example.com/terms")
        let expectedAnchor = #URL("https://example.com/doc#foo")
        let copyright = try WebLink.RelationType("copyright")

        let actual = try WebLinks(##"</terms>; rel="copyright"; anchor="#foo""##, context: base)

        let link = try #require(actual.links.first)
        #expect(link.target == expectedTarget)
        #expect(link.anchor == expectedAnchor)
        #expect(link.anchorReference == "#foo")
        #expect(actual.url(for: copyright) == nil)
    }

    @Test("A second anchor is ignored, and the first is the context")
    func laterAnchorIgnored() throws {
        let base = #URL("https://example.com/doc")
        let expected = #URL("https://other.example.com/")

        let actual = try WebLinks(##"</a>; anchor="https://other.example.com/"; rel=next; anchor="#x""##, context: base)

        #expect(actual.links.first?.anchor == expected)
        #expect(actual.links.first?.targetAttributes.isEmpty == true)
    }

    // MARK: Target attributes

    @Test("RFC 8288 §3.5's first example gives its relation type and title")
    func previousChapter() throws {
        let base = #URL("http://example.com/TheBook/chapter3")
        let expected = #URL("http://example.com/TheBook/chapter2")
        let previous = try WebLink.RelationType("previous")

        let actual = try WebLinks(#"<http://example.com/TheBook/chapter2>; rel="previous"; title="previous chapter""#, context: base)

        #expect(actual.url(for: previous) == expected)
        #expect(actual.links.first?.title == "previous chapter")
    }

    @Test("title* is decoded from RFC 8187's encoding, as RFC 8288 §3.5's example has it")
    func extendedTitleDecoded() throws {
        let base = #URL("http://example.com/TheBook/chapter3")
        let fieldValue = "</TheBook/chapter2>; rel=\"previous\"; title*=UTF-8'de'letztes%20Kapitel, </TheBook/chapter4>; rel=\"next\"; title*=UTF-8'de'n%c3%a4chstes%20Kapitel"

        let actual = try WebLinks(fieldValue, context: base)

        #expect(actual.links.map(\.title) == ["letztes Kapitel", "n\u{E4}chstes Kapitel"])
        #expect(actual.links.last?[targetAttribute: "title*"] == "UTF-8'de'n%c3%a4chstes%20Kapitel")
    }

    @Test("title* wins over title, in either order")
    func extendedTitleWins() throws {
        let base = #URL("https://example.com/")

        let actual = try WebLinks(#"</a>; rel=next; title="EURO rates"; title*=utf-8''%e2%82%ac%20rates, </b>; rel=next; title*=UTF-8''%C2%A3; title=pound"#, context: base)

        #expect(actual.links.map(\.title) == ["\u{20AC} rates", "\u{A3}"])
    }

    @Test("A title* whose language is a well-formed RFC 5646 tag, in any case, or is left out, decodes", arguments: [
        "de", "en-US", "zh-Hant-TW", "x-private", "i-klingon", "EN-us", "ZH-hANT-tw", "X-Private", "I-KLINGON", "sl-rozaj-biske", "en-a-bbb-x-a-ccc", "",
    ])
    func wellFormedLanguageDecodes(language: String) throws {
        let base = #URL("https://example.com/")
        let expected = "\u{A3} rates"

        let actual = try WebLinks("</a>; rel=next; title=plain; title*=UTF-8'\(language)'%C2%A3%20rates", context: base)

        #expect(actual.links.first?.title == expected)
    }

    @Test("A title* that can't be decoded falls back to title", arguments: [
        "ISO-8859-1''%A3", "UTF-8'en'%zz", "UTF-8'en'%C3", "\"UTF-8'en'a b\"", "UTF-8'en'a*b", "UTF-8''%FF", "UTF-8'e_n'a", "utf-8-a", "''a", "UTF-8'a--b'a", "UTF-8'abcdefghi'a", "UTF-8'e'a", "UTF-8'en-'a", "UTF-8'en-a'a",
    ])
    func undecodableTitleFallsBack(extendedValue: String) throws {
        let base = #URL("https://example.com/")

        let actual = try WebLinks("</a>; rel=next; title=plain; title*=\(extendedValue)", context: base)

        #expect(actual.links.first?.title == "plain")
    }

    @Test("A title* sent as a quoted-string isn't decoded, as RFC 8187 §3.2.2 doesn't allow that notation: title stands, or there is no title")
    func quotedExtendedTitleIsNotDecoded() throws {
        let base = #URL("https://example.com/")
        let expected: [String?] = ["pound", nil]

        let actual = try WebLinks(#"</a>; rel=next; title*="UTF-8''%C2%A3"; title=pound, </b>; rel=next; title*="UTF-8''%C2%A3""#, context: base)

        #expect(actual.links.map(\.title) == expected)
    }

    @Test("A title* sent as a quoted-string is sent back quoted, and differs from the same value sent as a token")
    func quotedExtendedTitleRoundTrips() throws {
        let base = #URL("https://example.com/")
        let quoted = try WebLinks(#"</a>; rel=next; title*="UTF-8''%C2%A3""#, context: base)
        let token = try WebLinks(#"</a>; rel=next; title*=UTF-8''%C2%A3"#, context: base)
        let expected = #"</a>; rel="next"; title*="UTF-8''%C2%A3""#

        let actual = quoted.fieldValue

        #expect(actual == expected)
        #expect(try WebLinks(actual, context: base) == quoted)
        #expect(quoted != token)
    }

    @Test("A name* attribute with no value, or an empty quoted one, reads and is sent back the same way")
    func emptyExtendedValueRoundTrips() throws {
        let base = #URL("https://example.com/")
        let sut = try WebLinks(#"</a>; rel=next; title*"#, context: base)
        let expected = #"</a>; rel="next"; title*="""#

        let actual = sut.fieldValue

        #expect(actual == expected)
        #expect(try WebLinks(actual, context: base) == sut)
    }

    @Test("A link with neither title nor title* has no title")
    func noTitle() throws {
        let base = #URL("https://example.com/")

        let actual = try WebLinks("</a>; rel=next", context: base)

        #expect(actual.links.first?.title == nil)
    }

    @Test("A second media, title, title* or type is ignored, and every hreflang and extension attribute is kept")
    func singletonAttributes() throws {
        let base = #URL("https://example.com/")
        let fieldValue = #"</a>; rel=alternate; type="text/html"; hreflang=de; title=one; media=screen; title*=UTF-8''x; TYPE="text/plain"; hreflang=fr; Title=two; media=print; title*=UTF-8''y; x-ext=1; x-ext=2; rev=made"#
        let expected: [(String, String)] = [
            ("type", "text/html"), ("hreflang", "de"), ("title", "one"), ("media", "screen"), ("title*", "UTF-8''x"),
            ("hreflang", "fr"), ("x-ext", "1"), ("x-ext", "2"), ("rev", "made"),
        ]

        let actual = try WebLinks(fieldValue, context: base)

        let attributes = try #require(actual.links.first?.targetAttributes)
        #expect(attributes.map(\.name) == expected.map(\.0))
        #expect(attributes.map(\.value) == expected.map(\.1))
        #expect(actual.links.first?[targetAttribute: "TYPE"] == "text/html")
    }

    @Test("A link-param with no value reads as the empty string, and whitespace around = is allowed")
    func valuelessAndSpacedParameters() throws {
        let base = #URL("https://example.com/")

        let actual = try WebLinks("</a>; rel = next ; crossorigin ; type =\t\"text/html\"", context: base)

        let link = try #require(actual.links.first)
        #expect(link[targetAttribute: "crossorigin"] == "")
        #expect(link[targetAttribute: "type"] == "text/html")
        #expect(link.relationTypes == [.next])
    }

    // RFC 8288 §3.4.2: "When both forms are present, they SHOULD be considered to be the same
    // target attribute; applications SHOULD use the value of "name*" and ignore "name" in this
    // case."
    @Test("Looking up a name gives its name* decoded, in either order and any case, over name (RFC 8288 §3.4.2)", arguments: [
        #"</a>; rel=next; example="plain"; example*=UTF-8'en'caf%C3%A9"#,
        #"</a>; rel=next; EXAMPLE*=utf-8''caf%c3%a9; example=plain"#,
        #"</a>; rel=next; example*=UTF-8''caf%C3%A9"#,
    ])
    func starAttributeWinsOverPlain(fieldValue: String) throws {
        let base = #URL("https://example.com/")
        let expected: String = "café"

        let link = try #require(try WebLinks(fieldValue, context: base).links.first)

        #expect(link[targetAttribute: "Example"] == expected)
    }

    @Test("A name* that can't be decoded gives way to name, and asking for name* gives it as written", arguments: [
        #"ISO-8859-1''caf%E9"#, #"UTF-8''caf%"#, #"UTF-8''caf%FF"#, #"''cafe"#,
    ])
    func undecodableStarAttributeFallsBack(encoded: String) throws {
        let base = #URL("https://example.com/")
        let expectedPlain: String = "plain"
        let expectedRaw: String = encoded

        let link = try #require(try WebLinks("</a>; rel=next; example*=\(encoded); example=plain", context: base).links.first)

        #expect(link[targetAttribute: "example"] == expectedPlain)
        #expect(link[targetAttribute: "example*"] == expectedRaw)
    }

    // MARK: Errors

    @Test("A value that breaks the grammar throws MalformedWebLink", arguments: [
        "https://example.com/; rel=next",
        "<https://example.com/; rel=next",
        "</a>",
        "</a>; title=x",
        "</a>; rel=next;",
        "</a>; rel=next; ;",
        "</a>; rel=",
        "</a>; rel=\"\"",
        "</a>; rel=\" next\"",
        "</a>; rel=\"next \"",
        "</a>; rel=\"next\tlast\"",
        "</a>; rel=\"a_b\"",
        "</a>; rel=http://example.com/rel",
        "</a>; rel=\"next",
        "</a>; rel=next junk",
        "</a>; rel=next </b>; rel=next",
        "</a> rel=next",
        "</a b>; rel=next",
        "</caf\u{E9}>; rel=next",
        "</a%zz>; rel=next",
        "<:x>; rel=next",
        "<//[;1::2:3]>; rel=next",
        "<//h:8https:https:@>; rel=next",
        "<https://bank.example@evil.example/>; rel=next",
        "</a>; rel=next; anchor=\"//u@example.com/\"",
        "</a>; rel=next; anchor=\"a b\"",
        "</a>; rel=next; title=\"x\\",
        "</a>; rel=next; =x",
        "</a>; rel=next; ti@tle=x",
        "</a>; rel=next; title=a\"b\"",
    ])
    func malformedThrows(fieldValue: String) throws {
        let base = #URL("https://example.com/")

        #expect(throws: MalformedWebLink.self) { try WebLinks(fieldValue, context: base) }
    }

    @Test("A relative target against a base URL with no scheme throws MalformedWebLink")
    func relativeAgainstRelativeBaseThrows() throws {
        let base = #URL("a/b")

        #expect(throws: MalformedWebLink.self) { try WebLinks("<c>; rel=next", context: base) }
    }

    @Test("An http or https target with an empty host throws MalformedWebLink, as RFC 9110 §4.2.1 and §4.2.2 say a recipient must reject it", arguments: [
        "<http:///a>; rel=next", "<https://>; rel=next", "<https:///path>; rel=next", "<//>; rel=next",
        "<https://example.com/a>; rel=next, <https:///b>; rel=prev",
    ])
    func emptyHostThrows(fieldValue: String) throws {
        let base = #URL("https://example.com/")

        #expect(throws: MalformedWebLink.self) { try WebLinks(fieldValue, context: base) }
    }

    @Test("A relative target against an https base, and a target of another scheme without a host, still read")
    func hostlessElsewhereReads() throws {
        let base = #URL("https://example.com/a/")
        let expected = ["https://example.com/a/b", "urn:isbn:0451450523", "mailto:someone@example.com"]

        let actual = try WebLinks("<b>; rel=next, <urn:isbn:0451450523>; rel=related, <mailto:someone@example.com>; rel=author", context: base)

        #expect(actual.links.map(\.target.absoluteString) == expected)
    }

    @Test("A target with a scheme or an authority has its dot segments removed, as RFC 3986 §5.2.2 says")
    func dotSegmentsRemovedWithSchemeOrAuthority() throws {
        let base = #URL("http://a/b/c/d;p?q")
        let expected = ["http://h/b", "http://h/a/c"]

        let actual = try WebLinks("<http://h/a/../b>; rel=next, <//h/a/./b/../c>; rel=last", context: base)

        #expect(actual.links.map(\.target.absoluteString) == expected)
    }

    @Test("A target with a scheme and no authority has its dot segments removed too, so x:. is x:, an empty port stays, and a path left starting with // keeps /. in front (RFC 3986 §5.2.2, §3.3)")
    func dotSegmentsRemovedWithoutAuthority() throws {
        let base = #URL("https://e.com/a/b?q")
        let expected = ["x:", "x:/b", "https://h:/b", "x:/.//h"]

        let actual = try WebLinks("<x:.>; rel=prev, <x:/a/../b>; rel=next, <//h:/a/../b>; rel=last, <x:/a/..//h>; rel=first", context: base)

        #expect(actual.links.map(\.target.absoluteString) == expected)
    }

    // MARK: Serialization

    @Test("A value serializes with rel, anchor and title quoted, other values quoted only when they must be, and parses back to itself")
    func serialization() throws {
        let base = #URL("https://example.com/a/")
        let sut = try WebLinks(#" <b?c=1,2> ;REL=next;Anchor=#x; title=t; type="text/html"; x="a b", <//cdn.example.com/>; rel="first last"; crossorigin"#, context: base)
        let expected = ##"<b?c=1,2>; rel="next"; anchor="#x"; title="t"; type="text/html"; x="a b", <//cdn.example.com/>; rel="first last"; crossorigin="""##
        let link = try #require(HTTPField.Name("Link"))
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(fields[link] == expected)
        #expect(try fields.value(WebLinks.self, context: base) == sut)
    }

    @Test("The empty list serializes as an empty value")
    func emptySerialization() throws {
        let base = #URL("https://example.com/")
        let sut = try WebLinks("", context: base)

        let actual = sut.fieldValue

        #expect(actual == "")
    }
}
