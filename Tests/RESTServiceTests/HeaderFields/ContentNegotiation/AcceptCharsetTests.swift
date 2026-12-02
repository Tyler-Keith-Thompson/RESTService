import HTTPTypes
import RESTService
import Testing

@Suite("AcceptCharset")
struct AcceptCharsetTests {
    // MARK: Parsing

    @Test("RFC 9110 §12.5.2's example parses to its charsets and weights, in order")
    func rfcExample() throws {
        let expectedCharsets: [String] = ["iso-8859-5", "unicode-1-1"]
        let expectedThousandths: [Int] = [1000, 800]

        let actual = try AcceptCharset("iso-8859-5, unicode-1-1;q=0.8")

        #expect(actual.preferences.map(\.charset) == expectedCharsets)
        #expect(actual.preferences.map(\.quality.thousandths) == expectedThousandths)
    }

    @Test("`*`, alone or beside named charsets, is a charset like any other (RFC 9110 §12.5.2)", arguments: [
        ("*", ["*"], [1000]),
        ("utf-8, *;q=0", ["utf-8", "*"], [1000, 0]),
        ("*;q=0.1, utf-8", ["*", "utf-8"], [100, 1000]),
    ])
    func wildcard(fieldValue: String, charsets: [String], thousandths: [Int]) throws {
        let expectedCharsets: [String] = charsets
        let expectedThousandths: [Int] = thousandths

        let actual = try AcceptCharset(fieldValue)

        #expect(actual.preferences.map(\.charset) == expectedCharsets)
        #expect(actual.preferences.map(\.quality.thousandths) == expectedThousandths)
    }

    @Test("An empty value, or one of empty elements, is no preferences (RFC 9110 §5.6.1)", arguments: ["", " ", ",", " ,\t, "])
    func emptyValue(fieldValue: String) throws {
        let expected: [AcceptCharset.Preference] = []

        let actual = try AcceptCharset(fieldValue)

        #expect(actual.preferences == expected)
    }

    @Test("One charset parses to one preference")
    func oneElement() throws {
        let expected = try [AcceptCharset.Preference(charset: "utf-8", quality: QualityValue(thousandths: 1000))]

        let actual = try AcceptCharset("utf-8")

        #expect(actual.preferences == expected)
    }

    @Test("A field on two lines reads as one list, under the name Accept-Charset")
    func repeatedField() throws {
        let name = try #require(HTTPField.Name("Accept-Charset"))
        var fields = HTTPFields()
        fields.append(HTTPField(name: name, value: "utf-8"))
        fields.append(HTTPField(name: name, value: "iso-8859-1;q=0.5"))
        let expected = try [
            AcceptCharset.Preference(charset: "utf-8", quality: QualityValue(thousandths: 1000)),
            AcceptCharset.Preference(charset: "iso-8859-1", quality: QualityValue(thousandths: 500)),
        ]

        let actual = try fields.value(AcceptCharset.self)

        #expect(actual?.preferences == expected)
    }

    @Test("Charsets compare case-insensitively (RFC 9110 §8.3.2), weights exactly, and order matters")
    func equality() throws {
        let sut = try AcceptCharset("utf-8, iso-8859-1;q=0.5")
        let recased = try AcceptCharset("UTF-8;q=1.000, ISO-8859-1 ; Q=0.50")
        let reweighted = try AcceptCharset("utf-8, iso-8859-1;q=0.4")
        let reordered = try AcceptCharset("iso-8859-1;q=0.5, utf-8")

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut != reweighted)
        #expect(sut != reordered)
    }

    // MARK: Serializing

    @Test("The value is sent as its preferences in order, joined by a comma and a space, q left out at 1; empty for none")
    func serializing() throws {
        let sut = try AcceptCharset([
            AcceptCharset.Preference(charset: "utf-8", quality: QualityValue(thousandths: 1000)),
            AcceptCharset.Preference(charset: "*", quality: QualityValue(thousandths: 1)),
        ])
        let empty = AcceptCharset([])
        let expected: String = "utf-8, *;q=0.001"
        let expectedEmpty: String = ""

        let actual = sut.fieldValue
        let actualEmpty = empty.fieldValue

        #expect(actual == expected)
        #expect(actualEmpty == expectedEmpty)
    }

    // MARK: Errors

    @Test("An element that isn't a token, or a malformed weight, throws MalformedContentNegotiation", arguments: [
        "utf 8", "utf-8 iso-8859-1", "{utf-8}", "\"utf-8\"", "utf-8;q=2", "utf-8;charset=x", "utf-8;", "utf-8;q=.5",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedContentNegotiation()) { try AcceptCharset(fieldValue) }
    }

    @Test("Building a preference from a charset that isn't a token throws MalformedContentNegotiation", arguments: ["", "utf 8", "{x}", "ü"])
    func buildingMalformed(charset: String) throws {
        let quality = try QualityValue(thousandths: 1000)

        #expect(throws: MalformedContentNegotiation()) { try AcceptCharset.Preference(charset: charset, quality: quality) }
    }
}
