import Foundation
import RESTService
import Testing
import URLMacro

@Suite("WebLink: the type and hreflang hints (RFC 8288 §3.4.1)")
struct WebLinkHintsTests {
    @Test("A type that is type-name/subtype-name reads as that MediaType", arguments: [
        ("text/html", "text", "html"),
        ("application/vnd.api+json", "application", "vnd.api+json"),
        ("Image/SVG+XML", "Image", "SVG+XML"),
        ("a/b", "a", "b"),
        ("x/1!#$&-^_.+", "x", "1!#$&-^_.+"),
    ])
    func typeReads(value: String, expectedType: String, expectedSubtype: String) throws {
        let base = #URL("https://example.com/")
        let expected = try MediaType(type: expectedType, subtype: expectedSubtype)

        let actual = try WebLinks("</a>; rel=alternate; type=\"\(value)\"", context: base).links.first?.type

        #expect(actual == expected)
    }

    @Test("A name of 127 characters is a restricted-name, and one of 128 is not (RFC 6838 §4.2)")
    func typeNameLengthBoundary() throws {
        let base = #URL("https://example.com/")
        let longest = String(repeating: "a", count: 127)
        let tooLong = String(repeating: "a", count: 128)
        let expected = try MediaType(type: longest, subtype: "b")

        let actualLongest = try WebLinks("</a>; rel=alternate; type=\"\(longest)/b\"", context: base).links.first?.type
        let actualTooLong = try WebLinks("</a>; rel=alternate; type=\"\(tooLong)/b\"", context: base).links.first?.type

        #expect(actualLongest == expected)
        #expect(actualTooLong == nil)
    }

    @Test("A type outside type-name/subtype-name gives nil, and the link keeps its target and attribute", arguments: [
        "html", "text/", "/html", "text/html; charset=utf-8", " text/html", "text/html ", "text/html/x", "-text/html", "text/.html", "text/ht ml", "text/ht*ml", "",
    ])
    func malformedTypeIsNil(value: String) throws {
        let base = #URL("https://example.com/")
        let expectedTarget = #URL("https://example.com/a")
        let expectedValue = value

        let link = try #require(try WebLinks("</a>; rel=alternate; type=\"\(value)\"", context: base).links.first)

        #expect(link.type == nil)
        #expect(link.target == expectedTarget)
        #expect(link[targetAttribute: "type"] == expectedValue)
    }

    @Test("A link without a type has none")
    func absentTypeIsNil() throws {
        let base = #URL("https://example.com/")

        let actual = try WebLinks("</a>; rel=next", context: base).links.first?.type

        #expect(actual == nil)
    }

    @Test("Only the first type counts, as a second is ignored (RFC 8288 §3.4.1)")
    func firstTypeCounts() throws {
        let base = #URL("https://example.com/")
        let expected = try MediaType(type: "text", subtype: "html")

        let actual = try WebLinks("</a>; rel=alternate; type=\"text/html\"; TYPE=\"text/plain\"", context: base).links.first?.type

        #expect(actual == expected)
    }

    @Test("Every hreflang that is a well-formed language tag reads, in order and in any case (RFC 5646 §2.1)")
    func hreflangsRead() throws {
        let base = #URL("https://example.com/")
        let expected = [
            try LanguageTag(subtags: ["de"]),
            try LanguageTag(subtags: ["en", "US"]),
            try LanguageTag(subtags: ["zh", "Hant", "TW"]),
            try LanguageTag(subtags: ["x", "private"]),
            try LanguageTag(subtags: ["i", "klingon"]),
        ]

        let actual = try WebLinks("</a>; rel=alternate; hreflang=de; HrefLang=EN-us; hreflang=zh-Hant-TW; hreflang=x-private; hreflang=\"i-klingon\"", context: base).links.first?.hreflangs

        #expect(actual == expected)
    }

    @Test("An hreflang that isn't a well-formed language tag is left out, and the others are kept", arguments: [
        "a--b", "abcdefghi", "en_US", "e", "en-", "en-a", "a b", "",
    ])
    func malformedHreflangIsLeftOut(value: String) throws {
        let base = #URL("https://example.com/")
        let expected = [try LanguageTag(subtags: ["de"]), try LanguageTag(subtags: ["fr"])]

        let actual = try WebLinks("</a>; rel=alternate; hreflang=de; hreflang=\"\(value)\"; hreflang=fr", context: base).links.first?.hreflangs

        #expect(actual == expected)
    }

    @Test("A link without an hreflang has none")
    func absentHreflangIsEmpty() throws {
        let base = #URL("https://example.com/")
        let expected: [LanguageTag] = []

        let actual = try WebLinks("</a>; rel=next", context: base).links.first?.hreflangs

        #expect(actual == expected)
    }
}
