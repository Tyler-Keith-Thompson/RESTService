import HTTPTypes
import RESTService
import Testing

@Suite("IfMatch and IfNoneMatch")
struct IfMatchTests {
    @Test("* parses as any, with or without whitespace around it", arguments: ["*", " *", "* ", "\t * \t"])
    func any(fieldValue: String) throws {
        let actualIfMatch = try IfMatch(fieldValue)
        let actualIfNoneMatch = try IfNoneMatch(fieldValue)

        #expect(actualIfMatch == .any)
        #expect(actualIfNoneMatch == .any)
    }

    @Test("A list of tags parses in order")
    func list() throws {
        let expected = try [EntityTag(opaqueTag: "xyzzy"), EntityTag(opaqueTag: "r2d2xxxx", isWeak: true), EntityTag(opaqueTag: "c3piozzzz")]

        let actualIfMatch = try IfMatch(#""xyzzy", W/"r2d2xxxx", "c3piozzzz""#)
        let actualIfNoneMatch = try IfNoneMatch(#""xyzzy", W/"r2d2xxxx", "c3piozzzz""#)

        #expect(actualIfMatch == .entityTags(expected))
        #expect(actualIfNoneMatch == .entityTags(expected))
    }

    @Test("One tag is a list of one")
    func oneTag() throws {
        let expected = try [EntityTag(opaqueTag: "xyzzy")]

        let actual = try IfMatch(#""xyzzy""#)

        #expect(actual == .entityTags(expected))
    }

    @Test("Optional whitespace around commas, and empty elements, are skipped (RFC 9110 §5.6.1.2)", arguments: [
        #""a","b""#, #""a" , "b""#, "\"a\"\t,\t\"b\"", #""a",,"b""#, #", "a", , "b", "#, #",,"a",,,"b",,"#, " \"a\" ,\t, \"b\" ",
    ])
    func listWhitespaceAndEmptyElements(fieldValue: String) throws {
        let expected = try [EntityTag(opaqueTag: "a"), EntityTag(opaqueTag: "b")]

        let actualIfMatch = try IfMatch(fieldValue)
        let actualIfNoneMatch = try IfNoneMatch(fieldValue)

        #expect(actualIfMatch == .entityTags(expected))
        #expect(actualIfNoneMatch == .entityTags(expected))
    }

    @Test("A comma inside a tag belongs to the tag")
    func commaInsideTag() throws {
        let expected = try [EntityTag(opaqueTag: "a,b"), EntityTag(opaqueTag: ",")]

        let actual = try IfNoneMatch(#""a,b", ",""#)

        #expect(actual == .entityTags(expected))
    }

    @Test("A value with no tags is the empty list", arguments: ["", " ", ",", " , ,\t"])
    func emptyList(fieldValue: String) throws {
        let expected: [EntityTag] = []

        let actual = try IfMatch(fieldValue)

        #expect(actual == .entityTags(expected))
    }

    @Test("A field on two lines reads as one list")
    func repeatedField() throws {
        let fields: HTTPFields = [.ifNoneMatch: #""a""#, .ifNoneMatch: #"W/"b""#]
        let expected = try IfNoneMatch.entityTags([EntityTag(opaqueTag: "a"), EntityTag(opaqueTag: "b", isWeak: true)])

        let actual = try fields.value(IfNoneMatch.self)

        #expect(actual == expected)
    }

    @Test("A malformed element, a missing comma, or * mixed into a list throws MalformedEntityTag", arguments: [
        "abc", #""a" "b""#, #""a"W/"b""#, #"w/"a""#, #""a", b"#, #""a"#, #""a b""#, "\"a\u{01}\"", "*,", ",*", #"*, "a""#,
        #""a", *"#, "**", "* *", #"*"a""#, #""a", "b"x"#,
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedEntityTag()) { try IfMatch(fieldValue) }
        #expect(throws: MalformedEntityTag()) { try IfNoneMatch(fieldValue) }
    }

    @Test("A field holding * on one line and a tag on another throws")
    func anyOnOneLineOfTwo() throws {
        let fields: HTTPFields = [.ifMatch: "*", .ifMatch: #""a""#]

        #expect(throws: MalformedEntityTag()) { try fields.value(IfMatch.self) }
    }

    @Test("any is sent as *, and tags separated by a comma and a space")
    func fieldValue() throws {
        let tags = try [EntityTag(opaqueTag: "a"), EntityTag(opaqueTag: "b", isWeak: true)]
        let expectedAny: String = "*"
        let expectedList: String = #""a", W/"b""#

        let actualAny = IfMatch.any.fieldValue
        let actualList = IfNoneMatch.entityTags(tags).fieldValue

        #expect(actualAny == expectedAny)
        #expect(actualList == expectedList)
    }

    @Test("The values name their fields")
    func fieldNames() {
        let expectedIfMatch: HTTPField.Name = .ifMatch
        let expectedIfNoneMatch: HTTPField.Name = .ifNoneMatch

        #expect(IfMatch.fieldName == expectedIfMatch)
        #expect(IfNoneMatch.fieldName == expectedIfNoneMatch)
    }
}
