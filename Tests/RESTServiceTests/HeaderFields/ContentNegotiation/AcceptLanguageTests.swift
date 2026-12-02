import HTTPTypes
import RESTService
import Testing

@Suite("AcceptLanguage")
struct AcceptLanguageTests {
    // MARK: Parsing

    @Test("RFC 9110 §12.5.4's example parses to its language ranges and weights, in order")
    func rfcExample() throws {
        let expectedSubtags: [[String]] = [["da"], ["en", "gb"], ["en"]]
        let expectedThousandths: [Int] = [1000, 800, 700]

        let actual = try AcceptLanguage("da, en-gb;q=0.8, en;q=0.7")

        #expect(actual.preferences.map(\.languageRange.subtags) == expectedSubtags)
        #expect(actual.preferences.map(\.quality.thousandths) == expectedThousandths)
    }

    @Test("A basic language range reads as its subtags, as written (RFC 4647 §2.1)", arguments: [
        ("*", ["*"]), ("a", ["a"]), ("abcdefgh", ["abcdefgh"]), ("en-GB", ["en", "GB"]), ("es-419", ["es", "419"]),
        ("zh-Hant-TW", ["zh", "Hant", "TW"]), ("x-12345678", ["x", "12345678"]), ("i-a1-2b", ["i", "a1", "2b"]),
    ])
    func languageRanges(fieldValue: String, subtags: [String]) throws {
        let expected = try [AcceptLanguage.Preference(languageRange: LanguageRange(subtags: subtags), quality: QualityValue(thousandths: 1000))]
        let expectedSubtags: [String] = subtags

        let actual = try AcceptLanguage(fieldValue)

        #expect(actual.preferences == expected)
        #expect(actual.preferences.first?.languageRange.subtags == expectedSubtags)
    }

    @Test("`*` takes a weight like any other range")
    func wildcardWithWeight() throws {
        let expected = try [
            AcceptLanguage.Preference(languageRange: LanguageRange(subtags: ["fr"]), quality: QualityValue(thousandths: 1000)),
            AcceptLanguage.Preference(languageRange: LanguageRange(subtags: ["*"]), quality: QualityValue(thousandths: 500)),
        ]

        let actual = try AcceptLanguage("fr, *;q=0.5")

        #expect(actual.preferences == expected)
    }

    @Test("An empty value, or one of empty elements, is no preferences (RFC 9110 §5.6.1)", arguments: ["", "\t", ",,", " , "])
    func emptyValue(fieldValue: String) throws {
        let expected: [AcceptLanguage.Preference] = []

        let actual = try AcceptLanguage(fieldValue)

        #expect(actual.preferences == expected)
    }

    @Test("A field on two lines reads as one list")
    func repeatedField() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .acceptLanguage, value: "de-CH"))
        fields.append(HTTPField(name: .acceptLanguage, value: "de;q=0.9"))
        let expected = try [
            AcceptLanguage.Preference(languageRange: LanguageRange(subtags: ["de", "CH"]), quality: QualityValue(thousandths: 1000)),
            AcceptLanguage.Preference(languageRange: LanguageRange(subtags: ["de"]), quality: QualityValue(thousandths: 900)),
        ]

        let actual = try fields.value(AcceptLanguage.self)

        #expect(actual?.preferences == expected)
    }

    @Test("Language ranges compare case-insensitively (RFC 4647 §2), weights exactly, and order matters")
    func equality() throws {
        let sut = try AcceptLanguage("en-GB, en;q=0.5")
        let recased = try AcceptLanguage("EN-gb, En;Q=0.5")
        let reweighted = try AcceptLanguage("en-GB, en;q=0.4")
        let reordered = try AcceptLanguage("en;q=0.5, en-GB")

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut != reweighted)
        #expect(sut != reordered)
    }

    // MARK: Serializing

    @Test("The value is sent as its preferences in order, subtags joined by hyphens, q left out at 1; empty for none")
    func serializing() throws {
        let sut = try AcceptLanguage([
            AcceptLanguage.Preference(languageRange: LanguageRange(subtags: ["en", "GB"]), quality: QualityValue(thousandths: 1000)),
            AcceptLanguage.Preference(languageRange: LanguageRange(subtags: ["*"]), quality: QualityValue(thousandths: 0)),
        ])
        let empty = AcceptLanguage([])
        let expected: String = "en-GB, *;q=0"
        let expectedEmpty: String = ""

        let actual = sut.fieldValue
        let actualEmpty = empty.fieldValue

        #expect(actual == expected)
        #expect(actualEmpty == expectedEmpty)
    }

    // MARK: Errors

    @Test("An element that isn't a basic language range throws MalformedContentNegotiation (RFC 4647 §2.1)", arguments: [
        "abcdefghi", "en-abcdefghi", "1en", "en-", "-en", "en--GB", "en_GB", "*-GB", "en-*", "**", "e n", "en GB", "en-GB;q=1.5", "é", "en;level=1",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedContentNegotiation()) { try AcceptLanguage(fieldValue) }
    }

    @Test("Building a language range from subtags RFC 4647 §2.1 doesn't allow throws MalformedContentNegotiation", arguments: [
        [], [""], ["abcdefghi"], ["e1"], ["1"], ["en", ""], ["en", "abcdefghi"], ["en", "a-b"], ["*", "GB"], ["en", "*"], ["en-GB"], ["é"],
    ])
    func buildingMalformed(subtags: [String]) {
        #expect(throws: MalformedContentNegotiation()) { try LanguageRange(subtags: subtags) }
    }
}
