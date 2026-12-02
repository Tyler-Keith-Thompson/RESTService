import HTTPTypes
import RESTService
import Testing

@Suite("AcceptEncoding")
struct AcceptEncodingTests {
    // MARK: Parsing

    @Test("RFC 9110 §12.5.3's examples parse to their codings and weights, in order", arguments: [
        ("compress, gzip", ["compress", "gzip"], [1000, 1000]),
        ("*", ["*"], [1000]),
        ("compress;q=0.5, gzip;q=1.0", ["compress", "gzip"], [500, 1000]),
        ("gzip;q=1.0, identity; q=0.5, *;q=0", ["gzip", "identity", "*"], [1000, 500, 0]),
    ])
    func rfcExamples(fieldValue: String, codings: [String], thousandths: [Int]) throws {
        let expectedCodings: [String] = codings
        let expectedThousandths: [Int] = thousandths

        let actual = try AcceptEncoding(fieldValue)

        #expect(actual.preferences.map(\.coding) == expectedCodings)
        #expect(actual.preferences.map(\.quality.thousandths) == expectedThousandths)
    }

    @Test("An empty value, RFC 9110 §12.5.3's `Accept-Encoding:` example, is no preferences: no content coding wanted", arguments: [
        "", " ", "\t", ",", " , ,\t",
    ])
    func emptyValue(fieldValue: String) throws {
        let expected: [AcceptEncoding.Preference] = []

        let actual = try AcceptEncoding(fieldValue)

        #expect(actual.preferences == expected)
    }

    @Test("A present empty field reads as no preferences, and an absent one as nil")
    func emptyAndAbsentFields() throws {
        let empty: HTTPFields = [.acceptEncoding: ""]
        let absent: HTTPFields = [.accept: "*/*"]
        let expected: [AcceptEncoding.Preference] = []

        let actualEmpty = try empty.value(AcceptEncoding.self)
        let actualAbsent = try absent.value(AcceptEncoding.self)

        #expect(actualEmpty?.preferences == expected)
        #expect(actualAbsent == nil)
    }

    @Test("One coding parses to one preference")
    func oneElement() throws {
        let expected = try [AcceptEncoding.Preference(coding: "br", quality: QualityValue(thousandths: 1000))]

        let actual = try AcceptEncoding("br")

        #expect(actual.preferences == expected)
    }

    @Test("`*` and `identity` are codings like any other (RFC 9110 §12.5.3)")
    func wildcardAndIdentity() throws {
        let expected = try [
            AcceptEncoding.Preference(coding: "identity", quality: QualityValue(thousandths: 0)),
            AcceptEncoding.Preference(coding: "*", quality: QualityValue(thousandths: 1000)),
        ]

        let actual = try AcceptEncoding("identity;q=0, *")

        #expect(actual.preferences == expected)
    }

    @Test("Optional whitespace around commas and empty elements are skipped (RFC 9110 §5.6.1.2)", arguments: [
        "gzip,br;q=0.5", " gzip , br;q=0.5 ", ",gzip,,br;q=0.5,", "\tgzip\t,\t,\tbr ; q=0.5",
    ])
    func listWhitespaceAndEmptyElements(fieldValue: String) throws {
        let expected = try [
            AcceptEncoding.Preference(coding: "gzip", quality: QualityValue(thousandths: 1000)),
            AcceptEncoding.Preference(coding: "br", quality: QualityValue(thousandths: 500)),
        ]

        let actual = try AcceptEncoding(fieldValue)

        #expect(actual.preferences == expected)
    }

    @Test("A field on two lines reads as one list")
    func repeatedField() throws {
        var fields = HTTPFields()
        fields.append(HTTPField(name: .acceptEncoding, value: "gzip"))
        fields.append(HTTPField(name: .acceptEncoding, value: "br;q=0.1"))
        let expected = try [
            AcceptEncoding.Preference(coding: "gzip", quality: QualityValue(thousandths: 1000)),
            AcceptEncoding.Preference(coding: "br", quality: QualityValue(thousandths: 100)),
        ]

        let actual = try fields.value(AcceptEncoding.self)

        #expect(actual?.preferences == expected)
    }

    @Test("Codings compare case-insensitively (RFC 9110 §8.4.1), weights exactly, and order matters")
    func equality() throws {
        let sut = try AcceptEncoding("gzip;q=0.5, identity")
        let recased = try AcceptEncoding("GZip;Q=0.500, IDENTITY;q=1")
        let reweighted = try AcceptEncoding("gzip;q=0.6, identity")
        let reordered = try AcceptEncoding("identity, gzip;q=0.5")

        #expect(sut == recased)
        #expect(sut.hashValue == recased.hashValue)
        #expect(sut != reweighted)
        #expect(sut != reordered)
    }

    // MARK: Serializing

    @Test("The value is sent as its preferences in order, joined by a comma and a space, q left out at 1")
    func serializing() throws {
        let sut = try AcceptEncoding([
            AcceptEncoding.Preference(coding: "gzip", quality: QualityValue(thousandths: 1000)),
            AcceptEncoding.Preference(coding: "identity", quality: QualityValue(thousandths: 500)),
            AcceptEncoding.Preference(coding: "*", quality: QualityValue(thousandths: 0)),
        ])
        let expected: String = "gzip, identity;q=0.5, *;q=0"

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("No preferences are sent as an empty value, set on the fields under Accept-Encoding")
    func serializingEmpty() {
        let sut = AcceptEncoding([])
        let expected: String = ""
        var fields = HTTPFields()

        fields.setValue(sut)

        #expect(fields[.acceptEncoding] == expected)
    }

    // MARK: Errors

    @Test("An element that isn't a token, or two codings with no comma between them, throws MalformedContentNegotiation", arguments: [
        "gzip br", "gz/ip", "(gzip)", "\"gzip\"", "gzip,q=0.5", "gzip;level=1", "gzip\u{0}", "gzíp",
    ])
    func malformed(fieldValue: String) {
        #expect(throws: MalformedContentNegotiation()) { try AcceptEncoding(fieldValue) }
    }

    @Test("Building a preference from a coding that isn't a token throws MalformedContentNegotiation", arguments: ["", "g zip", "gzip;q=1", "é"])
    func buildingMalformed(coding: String) throws {
        let quality = try QualityValue(thousandths: 1000)

        #expect(throws: MalformedContentNegotiation()) { try AcceptEncoding.Preference(coding: coding, quality: quality) }
    }
}
