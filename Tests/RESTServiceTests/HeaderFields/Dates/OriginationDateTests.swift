import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("OriginationDate")
struct OriginationDateTests {
    @Test("Each of the three HTTP-date forms parses to the same instant", arguments: [
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994", " Sun, 06 Nov 1994 08:49:37 GMT\t",
    ])
    func threeForms(fieldValue: String) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: 784_111_777)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual.date == expected)
    }

    @Test("A response's Date field reads through HTTPFields")
    func readsFromHeaderFields() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let fields: HTTPFields = [.date: "Fri, 15 Jan 2027 08:00:00 GMT"]
        let expected = OriginationDate(Date(timeIntervalSince1970: 1_800_000_000))

        let actual = try fields.value(OriginationDate.self, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("Fields without a Date field read as nil")
    func absent() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let fields: HTTPFields = [.contentType: "text/plain"]

        let actual = try fields.value(OriginationDate.self, context: receivedAt)

        #expect(actual == nil)
    }

    @Test("Any four-digit year parses, and a year before 1900 reads as 1900-01-01 00:00:00 UTC", arguments: [
        ("Sat, 01 Jan 0000 00:00:00 GMT", TimeInterval(-2_208_988_800)), ("Sun, 31 Dec 1899 23:59:59 GMT", -2_208_988_800),
        ("Mon, 01 Jan 1900 00:00:00 GMT", -2_208_988_800), ("Fri, 31 Dec 9999 23:59:59 GMT", 253_402_300_799),
    ])
    func fourDigitYears(fieldValue: String, secondsSince1970: TimeInterval) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: secondsSince1970)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual.date == expected)
    }

    @Test("A date before 1900, as an IMF-fixdate or asctime, parses and reads as 1900-01-01 00:00:00 UTC", arguments: [
        "Sun, 10 Oct 1582 00:00:00 GMT", "Sun Oct 10 00:00:00 1582", "Sat Jan  1 00:00:00 0000",
    ])
    func parsesBefore1900(fieldValue: String) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: -2_208_988_800)
        let expectedFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual.date == expected)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A date before 1900 is sent as Mon, 01 Jan 1900 00:00:00 GMT, and 1900-01-01 00:00:00 itself unchanged", arguments: [
        TimeInterval(-12_219_724_800), -62_167_219_200, -2_208_988_801, -2_208_988_800,
    ])
    func sendsBefore1900(secondsSince1970: TimeInterval) {
        let expected = Date(timeIntervalSince1970: -2_208_988_800)
        let expectedFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"

        let actual = OriginationDate(Date(timeIntervalSince1970: secondsSince1970))

        #expect(actual.date == expected)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A leap second, 23:59:60, reads as the next day's 00:00:00")
    func leapSecond() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: 1_483_228_800)

        let actual = try OriginationDate("Sat, 31 Dec 2016 23:59:60 GMT", context: receivedAt)

        #expect(actual.date == expected)
    }

    @Test("An RFC 850 year more than 50 years after receipt is the most recent past year with those digits")
    func rfc850Century() throws {
        // Received 2026-11-29; 77 is 1977, and 75 is 2075.
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected1977 = Date(timeIntervalSince1970: 226_627_200)
        let expected2075 = Date(timeIntervalSince1970: 3_342_643_200)

        let actual1977 = try OriginationDate("Tuesday, 08-Mar-77 00:00:00 GMT", context: receivedAt)
        let actual2075 = try OriginationDate("Wednesday, 04-Dec-75 00:00:00 GMT", context: receivedAt)

        #expect(actual1977.date == expected1977)
        #expect(actual2075.date == expected2075)
    }

    @Test("A value that is no HTTP-date throws MalformedHTTPDate", arguments: [
        "", " ", "120", "sun, 06 Nov 1994 08:49:37 GMT", "Sun, 06 Nov 1994 08:49:37 UTC", "Sun, 06 Nov 1994 24:00:00 GMT",
        "Sun,  06 Nov 1994 08:49:37 GMT", "Thu, 29 Feb 2001 00:00:00 GMT", "Sunday, 06 Nov 1994 08:49:37 GMT", "Son, 06 Nov 1994 08:49:37 GMT",
        "Sun, 06 Nov 1994 08:49:37 GMTX", "Sun, 06 Nov 1994 08:49:37 GMT\n", "Sun Nov 6 08:49:37 1994", "Sun, 06 Nov 1994 23:58:60 GMT",
    ])
    func malformed(fieldValue: String) {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        #expect(throws: MalformedHTTPDate()) { try OriginationDate(fieldValue, context: receivedAt) }
    }

    @Test("An RFC 850 date whose two-digit year lands past 9999 throws MalformedHTTPDate")
    func rfc850PastRange() {
        // Received in 9990, 50 years on is 10040, so 40 is the year 10040.
        let receivedAt = Date(timeIntervalSince1970: 253_086_768_000)

        #expect(throws: MalformedHTTPDate()) { try OriginationDate("Monday, 01-Jan-40 00:00:00 GMT", context: receivedAt) }
    }

    @Test("A Date field on two lines throws, as the field is one HTTP-date")
    func twoLines() {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let fields: HTTPFields = [.date: "Sun, 06 Nov 1994 08:49:37 GMT", .date: "Mon, 07 Nov 1994 08:49:37 GMT"]

        #expect(throws: MalformedHTTPDate()) { try fields.value(OriginationDate.self, context: receivedAt) }
    }

    @Test("A date is sent as an IMF-fixdate, whichever form it was parsed from", arguments: [
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994", "Mon Nov  6 08:49:37 1994",
    ])
    func fieldValue(parsedFrom: String) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected: String = "Sun, 06 Nov 1994 08:49:37 GMT"

        let actual = try OriginationDate(parsedFrom, context: receivedAt).fieldValue

        #expect(actual == expected)
    }

    @Test("Setting the value writes the Date field as an IMF-fixdate")
    func setValue() {
        var fields = HTTPFields()
        let expected: String = "Sun, 06 Nov 1994 08:49:37 GMT"

        fields.setValue(OriginationDate(Date(timeIntervalSince1970: 784_111_777)))
        let actual = fields[.date]

        #expect(actual == expected)
    }

    @Test("A date's fraction of a second is dropped, so the value is the instant it sends")
    func dropsFraction() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: 784_111_777)
        let sut = OriginationDate(Date(timeIntervalSince1970: 784_111_777.75))

        let actual = try OriginationDate(sut.fieldValue, context: receivedAt)

        #expect(sut.date == expected)
        #expect(actual == sut)
    }

    @Test("A date before 1970 with a fraction of a second rounds down to the earlier second")
    func dropsFractionBefore1970() {
        let expected = Date(timeIntervalSince1970: -2)
        let expectedFieldValue: String = "Wed, 31 Dec 1969 23:59:58 GMT"

        let actual = OriginationDate(Date(timeIntervalSince1970: -1.25))

        #expect(actual.date == expected)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A date before 1900 becomes 1900-01-01 00:00:00 UTC, and one after 9999 becomes 9999-12-31 23:59:59 UTC")
    func clampsToRange() {
        let expectedEarliest = Date(timeIntervalSince1970: -2_208_988_800)
        let expectedLatest = Date(timeIntervalSince1970: 253_402_300_799)
        let expectedEarliestFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"
        let expectedLatestFieldValue: String = "Fri, 31 Dec 9999 23:59:59 GMT"

        let actualEarliest = OriginationDate(Date(timeIntervalSince1970: -1e15))
        let actualLatest = OriginationDate(Date(timeIntervalSince1970: 1e15))

        #expect(actualEarliest.date == expectedEarliest)
        #expect(actualLatest.date == expectedLatest)
        #expect(actualEarliest.fieldValue == expectedEarliestFieldValue)
        #expect(actualLatest.fieldValue == expectedLatestFieldValue)
    }

    @Test("The value names the Date field")
    func fieldName() {
        let expected: HTTPField.Name = .date

        let actual = OriginationDate.fieldName

        #expect(actual == expected)
    }
}
