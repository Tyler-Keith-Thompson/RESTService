import HTTPTypes
import RESTService
import Testing

@Suite("ContentLanguage")
struct ContentLanguageTests {
    // MARK: Parsing

    @Test("RFC 9110 §8.5's examples parse to their tags, in order", arguments: [
        ("da", [["da"]]),
        ("mi, en", [["mi"], ["en"]]),
    ])
    func rfcExamples(fieldValue: String, subtags: [[String]]) throws {
        let expected: [[String]] = subtags

        let actual = try ContentLanguage(fieldValue)

        #expect(actual.tags.map(\.subtags) == expected)
    }

    @Test("One tag parses to one tag, its subtags as written")
    func oneElement() throws {
        let expected = try [LanguageTag(subtags: ["zh", "Hant", "TW"])]
        let expectedSubtags: [[String]] = [["zh", "Hant", "TW"]]

        let actual = try ContentLanguage("zh-Hant-TW")

        #expect(actual.tags == expected)
        #expect(actual.tags.map(\.subtags) == expectedSubtags)
    }

    @Test("An empty value, or one of empty elements, is no tags (RFC 9110 §5.6.1)", arguments: ["", " ", "\t", ",", " , ,\t"])
    func emptyValue(fieldValue: String) throws {
        let expected: [LanguageTag] = []

        let actual = try ContentLanguage(fieldValue)

        #expect(actual.tags == expected)
    }

    @Test("Optional whitespace and empty elements around and between tags are skipped (RFC 9110 §5.6.1.2)")
    func recipientListForm() throws {
        let expected: [[String]] = [["en", "GB"], ["x", "pig", "latin"], ["i", "klingon"]]

        let actual = try ContentLanguage(" ,\ten-GB , ,x-pig-latin,i-klingon\t, ")

        #expect(actual.tags.map(\.subtags) == expected)
    }

    @Test("A field on two lines reads as one list, in order")
    func repeatedField() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .contentLanguage, value: "mi"))
        fields.append(HTTPField(name: .contentLanguage, value: "en"))
        let expected: [[String]] = [["mi"], ["en"]]

        let actual = try fields.value(ContentLanguage.self)

        #expect(actual?.tags.map(\.subtags) == expected)
    }

    @Test("A response without Content-Language reads as nil, content for every audience (RFC 9110 §8.5)")
    func absentIsNil() throws {
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(ContentLanguage.self)

        #expect(actual == nil)
    }

    @Test("Content-Language is read beside any Content-Type, not only text (RFC 9110 §8.5)", arguments: [
        "image/png", "application/octet-stream", "video/mp4", "text/html",
    ])
    func anyMediaType(contentType: String) throws {
        let fields: HTTPFields = [.contentType: contentType, .contentLanguage: "da"]
        let expected = try ContentLanguage([LanguageTag(subtags: ["da"])])

        let actual = try fields.value(ContentLanguage.self)

        #expect(actual == expected)
    }

    @Test("Lists compare their tags case-insensitively (RFC 5646 §2.1.1), and order matters")
    func equality() throws {
        let sut = try ContentLanguage("mi, en-NZ")
        let recased = try ContentLanguage("MI,EN-nz")
        let reordered = try ContentLanguage("en-NZ, mi")

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut != reordered)
    }

    // MARK: Serializing

    @Test("The value is sent as its tags in order, as written, separated by a comma and a space; empty for none")
    func serializing() throws {
        let sut = try ContentLanguage([LanguageTag(subtags: ["mi"]), LanguageTag(subtags: ["EN", "nz"])])
        let empty = ContentLanguage([])
        let expected: String = "mi, EN-nz"
        let expectedEmpty: String = ""
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(sut.fieldValue == expected)
        #expect(empty.fieldValue == expectedEmpty)
        #expect(fields[.contentLanguage] == expected)
    }

    // MARK: Errors

    @Test("An element that isn't a well-formed language tag, or two tags with no comma between them, throws MalformedRepresentationMetadata", arguments: [
        "e", "abcdefghi", "en-abcdefghi", "en_GB", "en-", "-en", "en--GB", "de-419-DE", "a-DE", "en-a", "tlh-a-b-foo", "en-x", "x",
        "i-foo", "*", "en-*", "en GB", "en;q=1", "en-US-Latn", "\u{E9}n", "en\u{01}", "en\n", "\"en\"",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedRepresentationMetadata()) { try ContentLanguage(fieldValue) }
    }
}
