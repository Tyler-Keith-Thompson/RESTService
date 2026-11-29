import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("EntityTag")
struct EntityTagTests {
    // MARK: Parsing

    @Test(#"W/"abc" is a weak tag of abc"#)
    func weakTag() throws {
        let expectedOpaqueTag: String = "abc"
        let expectedIsWeak: Bool = true

        let actual = try EntityTag(#"W/"abc""#)

        #expect(actual.opaqueTag == expectedOpaqueTag)
        #expect(actual.isWeak == expectedIsWeak)
    }

    @Test(#""abc" is a strong tag of abc"#)
    func strongTag() throws {
        let expectedOpaqueTag: String = "abc"
        let expectedIsWeak: Bool = false

        let actual = try EntityTag(#""abc""#)

        #expect(actual.opaqueTag == expectedOpaqueTag)
        #expect(actual.isWeak == expectedIsWeak)
    }

    @Test(#"The empty tag "" parses, strong or weak"#, arguments: [(#""""#, false), (#"W/"""#, true)])
    func emptyTag(fieldValue: String, expectedIsWeak: Bool) throws {
        let expectedOpaqueTag: String = ""

        let actual = try EntityTag(fieldValue)

        #expect(actual.opaqueTag == expectedOpaqueTag)
        #expect(actual.isWeak == expectedIsWeak)
    }

    @Test("A one-character tag parses")
    func oneCharacterTag() throws {
        let expected = try EntityTag(opaqueTag: "1")

        let actual = try EntityTag(#""1""#)

        #expect(actual == expected)
    }

    @Test("Every etagc may appear in a tag: !, # through ~, and characters beyond ASCII")
    func everyEntityTagCharacter() throws {
        let visible = String(decoding: [0x21] + Array(0x23 ... 0x7E), as: UTF8.self)
        let expectedOpaqueTag: String = visible + "é日本"

        let actual = try EntityTag("\"\(expectedOpaqueTag)\"")

        #expect(actual.opaqueTag == expectedOpaqueTag)
    }

    @Test("A backslash is an ordinary character, as an opaque-tag has no escaping")
    func backslashIsOrdinary() throws {
        let expectedOpaqueTag: String = #"a\b\"#

        let actual = try EntityTag(#""a\b\""#)

        #expect(actual.opaqueTag == expectedOpaqueTag)
    }

    @Test("Spaces and tabs around the value are ignored", arguments: [#" "a""#, #""a" "#, "\t W/\"a\" \t"])
    func whitespaceAroundValue(fieldValue: String) throws {
        let expectedOpaqueTag: String = "a"

        let actual = try EntityTag(fieldValue)

        #expect(actual.opaqueTag == expectedOpaqueTag)
    }

    @Test("A tag from a JSON body parses as the field does")
    func tagFromJSONBody() throws {
        struct Resource: Decodable {
            let etag: String
        }
        let body = Data(#"{"etag": "W/\"v2\""}"#.utf8)
        let expected = try EntityTag(opaqueTag: "v2", isWeak: true)
        let decoded = try JSONDecoder().decode(Resource.self, from: body)

        let actual = try EntityTag(decoded.etag)

        #expect(actual == expected)
    }

    // MARK: Malformed values

    @Test("A value that isn't one entity tag throws MalformedEntityTag", arguments: [
        "", " ", "abc", #""abc"#, #"abc""#, #"w/"abc""#, #"W/abc"#, #"W"abc""#, #"W/ "abc""#, #"/"abc""#, #""a"b""#, #""a"""#,
        #""a b""#, "\"a\tb\"", "\"a\u{01}b\"", "\"a\u{7F}b\"", "\"a\nb\"", #""a", "b""#, #""a" "b""#, "*", #""a"x"#, #"W/W/"a""#,
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedEntityTag()) { try EntityTag(fieldValue) }
    }

    @Test("An ETag field on two lines throws, as the field takes one tag")
    func repeatedField() throws {
        let fields: HTTPFields = [.eTag: #""a""#, .eTag: #""b""#]

        #expect(throws: MalformedEntityTag()) { try fields.value(EntityTag.self) }
    }

    @Test("An opaque tag holding a quote, a space or another control character throws MalformedEntityTag", arguments: [
        "a\"b", "a b", "\t", "\u{00}", "\u{1F}", "\u{7F}", "\"",
    ])
    func malformedOpaqueTag(opaqueTag: String) {
        #expect(throws: MalformedEntityTag()) { try EntityTag(opaqueTag: opaqueTag) }
    }

    // MARK: Serializing

    @Test("A tag is sent in quotes, after W/ when weak", arguments: [("abc", false, #""abc""#), ("abc", true, #"W/"abc""#), ("", false, #""""#)])
    func fieldValue(opaqueTag: String, isWeak: Bool, expected: String) throws {
        let sut = try EntityTag(opaqueTag: opaqueTag, isWeak: isWeak)

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("A tag is read from a response's ETag field")
    func readFromFields() throws {
        let fields: HTTPFields = [.eTag: #"W/"xyzzy""#]
        let expected = try EntityTag(opaqueTag: "xyzzy", isWeak: true)

        let actual = try fields.value(EntityTag.self)

        #expect(actual == expected)
    }

    @Test("Fields without ETag give nil")
    func absentField() throws {
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(EntityTag.self)

        #expect(actual == nil)
    }

    // MARK: Comparison

    // RFC 9110 §8.8.3.2, Table 3, both ways round, plus two strong tags that differ.
    @Test("Strong and weak comparison follow RFC 9110 §8.8.3.2's table", arguments: [
        (#"W/"1""#, #"W/"1""#, false, true),
        (#"W/"1""#, #"W/"2""#, false, false),
        (#"W/"1""#, #""1""#, false, true),
        (#""1""#, #"W/"1""#, false, true),
        (#""1""#, #""1""#, true, true),
        (#""1""#, #""2""#, false, false),
    ])
    func comparisonTable(first: String, second: String, expectedStrong: Bool, expectedWeak: Bool) throws {
        let sut = try EntityTag(first)
        let other = try EntityTag(second)

        let actualStrong = sut.strongly(matches: other)
        let actualWeak = sut.weakly(matches: other)

        #expect(actualStrong == expectedStrong)
        #expect(actualWeak == expectedWeak)
    }

    @Test(#"Weak comparison matches W/"a" with "a", and strong comparison doesn't"#)
    func weakMatchesStrong() throws {
        let weak = try EntityTag(#"W/"a""#)
        let strong = try EntityTag(#""a""#)

        let actualWeak = weak.weakly(matches: strong)
        let actualStrong = weak.strongly(matches: strong)

        #expect(actualWeak)
        #expect(!actualStrong)
    }

    @Test("Comparison is byte by byte, so canonically equivalent but different Unicode doesn't match")
    func comparisonIsByteWise() throws {
        let precomposed = try EntityTag(opaqueTag: "caf\u{E9}")
        let decomposed = try EntityTag(opaqueTag: "cafe\u{301}")

        let actualStrong = precomposed.strongly(matches: decomposed)
        let actualWeak = precomposed.weakly(matches: decomposed)
        let actualEqual = precomposed == decomposed

        #expect(!actualStrong)
        #expect(!actualWeak)
        #expect(!actualEqual)
    }

    @Test("Comparison is case-sensitive")
    func comparisonIsCaseSensitive() throws {
        let lower = try EntityTag(opaqueTag: "abc")
        let upper = try EntityTag(opaqueTag: "ABC")

        let actual = lower.weakly(matches: upper)

        #expect(!actual)
    }

    @Test("Equal tags have the same bytes and weakness, so two equal weak tags still don't match strongly")
    func equalityIsNeitherComparison() throws {
        let first = try EntityTag(#"W/"1""#)
        let second = try EntityTag(#"W/"1""#)

        let actualEqual = first == second
        let actualHashesEqual = first.hashValue == second.hashValue
        let actualStrong = first.strongly(matches: second)

        #expect(actualEqual)
        #expect(actualHashesEqual)
        #expect(!actualStrong)
    }
}
