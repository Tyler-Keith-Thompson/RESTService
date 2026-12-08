import RESTService
import Testing

// The qvalue grammar is the same in every content negotiation field; these read it through
// Accept-Encoding, whose elements are the simplest, `codings [ weight ]`.
@Suite("QualityValue")
struct QualityValueTests {
    // MARK: Parsing

    @Test("A qvalue reads as its weight in thousandths, with up to three decimals and trailing zeros (RFC 9110 §12.4.2)", arguments: [
        ("0", 0), ("0.", 0), ("0.0", 0), ("0.000", 0), ("0.001", 1), ("0.01", 10), ("0.1", 100), ("0.5", 500), ("0.50", 500), ("0.500", 500),
        ("0.123", 123), ("0.999", 999), ("1", 1000), ("1.", 1000), ("1.0", 1000), ("1.00", 1000), ("1.000", 1000),
    ])
    func qvalues(qvalue: String, thousandths: Int) throws {
        let expected = try QualityValue(thousandths: thousandths)

        let actual = try AcceptEncoding("gzip;q=\(qvalue)")

        #expect(actual.preferences.map(\.quality) == [expected])
    }

    @Test("An element with no weight weighs 1000 thousandths (RFC 9110 §12.4.2)")
    func noWeight() throws {
        let expected = try QualityValue(thousandths: 1000)

        let actual = try AcceptEncoding("gzip")

        #expect(actual.preferences.map(\.quality) == [expected])
    }

    @Test("The q is read in either case (RFC 9110 §12.4.2)")
    func uppercaseQ() throws {
        let expected = try QualityValue(thousandths: 250)

        let actual = try AcceptEncoding("gzip;Q=0.25")

        #expect(actual.preferences.map(\.quality) == [expected])
    }

    @Test("Optional whitespace around the semicolon is skipped (RFC 9110 §12.4.2's weight)", arguments: [
        "gzip;q=0.5", "gzip ;q=0.5", "gzip; q=0.5", "gzip ; q=0.5", "gzip\t;\tq=0.5", "gzip \t; \t q=0.5",
    ])
    func whitespaceAroundSemicolon(fieldValue: String) throws {
        let expected = try QualityValue(thousandths: 500)

        let actual = try AcceptEncoding(fieldValue)

        #expect(actual.preferences.map(\.quality) == [expected])
    }

    // MARK: Errors

    @Test("A q outside the qvalue grammar throws MalformedContentNegotiation (RFC 9110 §12.4.2)", arguments: [
        "1.001", "1.5", "1.0000", "2", "-0", "-1", "+1", ".5", "0.0001", "0.1234", "", "00", "01", "0.5.", "0;5", "0.a", "a", "1e0", "\"0.5\"", " 0.5",
    ])
    func malformedQvalue(qvalue: String) {
        let fieldValue: String = "gzip;q=\(qvalue)"

        #expect(throws: MalformedContentNegotiation()) { try AcceptEncoding(fieldValue) }
    }

    @Test("A weight that isn't `;q=` exactly throws MalformedContentNegotiation (RFC 9110 §12.4.2)", arguments: [
        "gzip;", "gzip;q", "gzip;q =0.5", "gzip;q= 0.5", "gzip;;q=0.5", "gzip;x=0.5", "gzip;qq=0.5", "gzip;q=0.5;q=0.5", "gzip q=0.5",
    ])
    func malformedWeight(fieldValue: String) {
        #expect(throws: MalformedContentNegotiation()) { try AcceptEncoding(fieldValue) }
    }

    // MARK: Building

    @Test("Building from 0 through 1000 thousandths keeps the weight", arguments: [0, 1, 500, 999, 1000])
    func building(thousandths: Int) throws {
        let expected: Int = thousandths

        let actual = try QualityValue(thousandths: thousandths)

        #expect(actual.thousandths == expected)
    }

    @Test("Building from below 0 or above 1000 thousandths throws MalformedContentNegotiation", arguments: [Int.min, -1000, -1, 1001, 2000, Int.max])
    func buildingOutOfRange(thousandths: Int) {
        #expect(throws: MalformedContentNegotiation()) { try QualityValue(thousandths: thousandths) }
    }

    // MARK: Serializing

    @Test("A weight is sent with at most three decimals and no trailing zero, and left out at 1 (RFC 9110 §12.4.2)", arguments: [
        (0, "gzip;q=0"), (1, "gzip;q=0.001"), (10, "gzip;q=0.01"), (100, "gzip;q=0.1"), (120, "gzip;q=0.12"), (500, "gzip;q=0.5"),
        (999, "gzip;q=0.999"), (1000, "gzip"),
    ])
    func serializing(thousandths: Int, expected: String) throws {
        let sut = try AcceptEncoding([AcceptEncoding.Preference(coding: .contentCoding(.gzip), quality: QualityValue(thousandths: thousandths))])

        let actual = sut.fieldValue

        #expect(actual == expected)
    }
}
