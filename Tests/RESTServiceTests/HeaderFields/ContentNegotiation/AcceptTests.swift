import HTTPTypes
import RESTService
import Testing

@Suite("Accept")
struct AcceptTests {
    // MARK: Parsing

    @Test("RFC 9110 §12.5.1's examples parse to their media ranges and weights, in order", arguments: [
        ("audio/*; q=0.2, audio/basic", ["audio/*", "audio/basic"], [200, 1000]),
        ("text/plain; q=0.5, text/html, text/x-dvi; q=0.8, text/x-c", ["text/plain", "text/html", "text/x-dvi", "text/x-c"], [500, 1000, 800, 1000]),
        ("text/*, text/plain, text/plain;format=flowed, */*", ["text/*", "text/plain", "text/plain;format=flowed", "*/*"], [1000, 1000, 1000, 1000]),
        (
            "text/*;q=0.3, text/plain;q=0.7, text/plain;format=flowed, text/plain;format=fixed;q=0.4, */*;q=0.5",
            ["text/*", "text/plain", "text/plain;format=flowed", "text/plain;format=fixed", "*/*"],
            [300, 700, 1000, 400, 500]
        ),
    ])
    func rfcExamples(fieldValue: String, mediaRanges: [String], thousandths: [Int]) throws {
        let expectedMediaRanges: [String] = mediaRanges
        let expectedThousandths: [Int] = thousandths

        let actual = try Accept(fieldValue)
        let actualMediaRanges = actual.preferences.map { preference in
            let range = preference.mediaRange
            return "\(range.type)/\(range.subtype)" + range.parameters.map { ";\($0.name)=\($0.value)" }.joined()
        }

        #expect(actualMediaRanges == expectedMediaRanges)
        #expect(actual.preferences.map(\.quality.thousandths) == expectedThousandths)
    }

    @Test("Every `*` form reads as a type or subtype of `*` (RFC 9110 §12.5.1)", arguments: [
        ("*/*", "*", "*"), ("text/*", "text", "*"), ("*/html", "*", "html"),
    ])
    func wildcards(fieldValue: String, type: String, subtype: String) throws {
        let expected = try [Accept.Preference(mediaRange: MediaRange(type: type, subtype: subtype), quality: QualityValue(thousandths: 1000))]

        let actual = try Accept(fieldValue)

        #expect(actual.preferences == expected)
    }

    @Test("Media type parameters are kept, the q among them read as the weight wherever it sits (RFC 9110 §12.5.1)", arguments: [
        "text/html;level=1;q=0.5", "text/html;q=0.5;level=1", "text/html ; Q=0.5 ; level=1", "text/html;level=\"1\";q=0.500",
    ])
    func weightAmongParameters(fieldValue: String) throws {
        let expected = try [
            Accept.Preference(
                mediaRange: MediaRange(type: "text", subtype: "html", parameters: [MediaType.Parameter(name: "level", value: "1")]),
                quality: QualityValue(thousandths: 500)
            ),
        ]

        let actual = try Accept(fieldValue)

        #expect(actual.preferences == expected)
    }

    @Test("An empty value, or one of empty elements, is no preferences (RFC 9110 §5.6.1)", arguments: ["", " ", ",", " ,\t, "])
    func emptyValue(fieldValue: String) throws {
        let expected: [Accept.Preference] = []

        let actual = try Accept(fieldValue)

        #expect(actual.preferences == expected)
    }

    @Test("One media range parses to one preference")
    func oneElement() throws {
        let expected = try [Accept.Preference(mediaRange: MediaRange(type: "application", subtype: "json"), quality: QualityValue(thousandths: 1000))]

        let actual = try Accept("application/json")

        #expect(actual.preferences == expected)
    }

    @Test("A comma inside a quoted parameter value belongs to the value")
    func commaInQuotedValue() throws {
        let expected = try [
            Accept.Preference(
                mediaRange: MediaRange(type: "text", subtype: "a", parameters: [MediaType.Parameter(name: "p", value: "x, y")]),
                quality: QualityValue(thousandths: 100)
            ),
            Accept.Preference(mediaRange: MediaRange(type: "text", subtype: "b"), quality: QualityValue(thousandths: 1000)),
        ]

        let actual = try Accept(#"text/a;p="x, y";q=0.1, text/b"#)

        #expect(actual.preferences == expected)
    }

    @Test("A field on two lines reads as one list")
    func repeatedField() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .accept, value: "application/json"))
        fields.append(HTTPField(name: .accept, value: "*/*;q=0.1"))
        let expected = try [
            Accept.Preference(mediaRange: MediaRange(type: "application", subtype: "json"), quality: QualityValue(thousandths: 1000)),
            Accept.Preference(mediaRange: MediaRange(type: "*", subtype: "*"), quality: QualityValue(thousandths: 100)),
        ]

        let actual = try fields.value(Accept.self)

        #expect(actual?.preferences == expected)
    }

    @Test("Media ranges compare as media types do, weights exactly, and order matters")
    func equality() throws {
        let sut = try Accept("text/html;charset=utf-8;level=1;q=0.5, */*")
        let recased = try Accept("TEXT/Html;Level=1;CHARSET=UTF-8;Q=0.50, */*;q=1")
        let otherValue = try Accept("text/html;charset=utf-8;level=2;q=0.5, */*")
        let reweighted = try Accept("text/html;charset=utf-8;level=1;q=0.6, */*")
        let reordered = try Accept("*/*, text/html;charset=utf-8;level=1;q=0.5")

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut != otherValue)
        #expect(sut != reweighted)
        #expect(sut != reordered)
    }

    // MARK: Serializing

    @Test("The value is sent with each q after its media range's parameters and left out at 1 (RFC 9110 §12.5.1)")
    func serializing() throws {
        let sut = try Accept([
            Accept.Preference(
                mediaRange: MediaRange(type: "text", subtype: "html", parameters: [MediaType.Parameter(name: "level", value: "a b")]),
                quality: QualityValue(thousandths: 700)
            ),
            Accept.Preference(mediaRange: MediaRange(type: "application", subtype: "json"), quality: QualityValue(thousandths: 1000)),
            Accept.Preference(mediaRange: MediaRange(type: "*", subtype: "*"), quality: QualityValue(thousandths: 0)),
        ])
        let expected: String = #"text/html;level="a b";q=0.7, application/json, */*;q=0"#

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("No preferences are sent as an empty value")
    func serializingEmpty() {
        let sut = Accept([])
        let expected: String = ""

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    // MARK: Errors

    @Test("A value that isn't a list of media ranges throws MalformedContentNegotiation", arguments: [
        "text", "text/", "/html", "text/html/x", "text /html", "text/ html", "text/html text/plain", "text/html;charset", "text/html;charset=",
        "text/html;charset = utf-8", "text/html;a=\"x", "(text)/html", "text/html;q=1.5", "text/html;q=.5", "text/html;q=0.0001", "text/html;q=",
        "text/html q=0.5",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedContentNegotiation()) { try Accept(fieldValue) }
    }

    @Test("A q whose value isn't a qvalue throws MalformedContentNegotiation rather than reading as a parameter, as RFC 9110 §12.5.1 has any q read as the weight", arguments: [
        "text/html;q=high", "text/html;Q=high", "text/html;q=high;level=1",
    ])
    func weightNotQualityValue(fieldValue: String) {
        #expect(throws: MalformedContentNegotiation()) { try Accept(fieldValue) }
    }

    @Test("A q given twice, in any case, throws MalformedContentNegotiation", arguments: [
        "text/html;q=0.5;q=0.5", "text/html;q=0.5;Q=0.6", "text/html;Q=1;level=1;q=0",
    ])
    func weightGivenTwice(fieldValue: String) {
        #expect(throws: MalformedContentNegotiation()) { try Accept(fieldValue) }
    }

    @Test("A quoted q throws MalformedContentNegotiation, as the weight's qvalue has no quoted form (RFC 9110 §12.4.2)")
    func quotedWeight() {
        let fieldValue: String = #"text/html;q="0.5""#

        #expect(throws: MalformedContentNegotiation()) { try Accept(fieldValue) }
    }

    @Test("A parameter given twice throws MalformedContentNegotiation (RFC 6838 §4.3)")
    func parameterGivenTwice() {
        let fieldValue: String = "text/html;level=1;LEVEL=2"

        #expect(throws: MalformedContentNegotiation()) { try Accept(fieldValue) }
    }

    @Test("Building a media range with a parameter named q, in any case, throws MalformedContentNegotiation", arguments: ["q", "Q"])
    func buildingWithWeightParameter(name: String) throws {
        let parameters = try [MediaType.Parameter(name: name, value: "0.5")]

        #expect(throws: MalformedContentNegotiation()) { try MediaRange(type: "text", subtype: "html", parameters: parameters) }
    }

    @Test("Building a media range from a type or subtype that isn't a token, or a parameter given twice, throws MalformedContentNegotiation")
    func buildingMalformed() throws {
        let parameters = try [MediaType.Parameter(name: "a", value: "1"), MediaType.Parameter(name: "A", value: "2")]

        #expect(throws: MalformedContentNegotiation()) { try MediaRange(type: "", subtype: "html") }
        #expect(throws: MalformedContentNegotiation()) { try MediaRange(type: "text", subtype: "ht ml") }
        #expect(throws: MalformedContentNegotiation()) { try MediaRange(type: "text/html", subtype: "*") }
        #expect(throws: MalformedContentNegotiation()) { try MediaRange(type: "text", subtype: "html", parameters: parameters) }
    }
}
