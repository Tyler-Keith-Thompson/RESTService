import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("LastModified, IfModifiedSince and IfUnmodifiedSince")
struct HTTPDateFieldTests {
    @Test("Each of the three HTTP-date forms parses to the same instant", arguments: [
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994", " Sun, 06 Nov 1994 08:49:37 GMT\t",
    ])
    func threeForms(fieldValue: String) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: 784_111_777)

        let actualLastModified = try LastModified(fieldValue, context: receivedAt)
        let actualIfModifiedSince = try IfModifiedSince(fieldValue, context: receivedAt)
        let actualIfUnmodifiedSince = try IfUnmodifiedSince(fieldValue, context: receivedAt)

        #expect(actualLastModified.date == expected)
        #expect(actualIfModifiedSince.date == expected)
        #expect(actualIfUnmodifiedSince.date == expected)
    }

    @Test("A day name that isn't the date's weekday parses as the date", arguments: [
        "Mon, 06 Nov 1994 08:49:37 GMT", "Monday, 06-Nov-94 08:49:37 GMT", "Mon Nov  6 08:49:37 1994",
    ])
    func wrongWeekday(fieldValue: String) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: 784_111_777)

        let actualLastModified = try LastModified(fieldValue, context: receivedAt)
        let actualIfModifiedSince = try IfModifiedSince(fieldValue, context: receivedAt)
        let actualIfUnmodifiedSince = try IfUnmodifiedSince(fieldValue, context: receivedAt)

        #expect(actualLastModified.date == expected)
        #expect(actualIfModifiedSince.date == expected)
        #expect(actualIfUnmodifiedSince.date == expected)
    }

    @Test("Any four-digit year parses, and a year before 1900 reads as 1900-01-01 00:00:00 UTC", arguments: [
        ("Sat, 01 Jan 0000 00:00:00 GMT", TimeInterval(-2_208_988_800)), ("Sun, 31 Dec 1899 23:59:59 GMT", -2_208_988_800),
        ("Mon, 01 Jan 1900 00:00:00 GMT", -2_208_988_800), ("Fri, 31 Dec 9999 23:59:59 GMT", 253_402_300_799),
    ])
    func fourDigitYears(fieldValue: String, secondsSince1970: TimeInterval) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: secondsSince1970)

        let actualLastModified = try LastModified(fieldValue, context: receivedAt)
        let actualIfModifiedSince = try IfModifiedSince(fieldValue, context: receivedAt)
        let actualIfUnmodifiedSince = try IfUnmodifiedSince(fieldValue, context: receivedAt)

        #expect(actualLastModified.date == expected)
        #expect(actualIfModifiedSince.date == expected)
        #expect(actualIfUnmodifiedSince.date == expected)
    }

    @Test("A date before 1900, as an IMF-fixdate or asctime, parses and reads as 1900-01-01 00:00:00 UTC", arguments: [
        "Sun, 10 Oct 1582 00:00:00 GMT", "Sun Oct 10 00:00:00 1582", "Sat Jan  1 00:00:00 0000",
    ])
    func parsesBefore1900(fieldValue: String) throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: -2_208_988_800)
        let expectedFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"

        let actualLastModified = try LastModified(fieldValue, context: receivedAt)
        let actualIfModifiedSince = try IfModifiedSince(fieldValue, context: receivedAt)
        let actualIfUnmodifiedSince = try IfUnmodifiedSince(fieldValue, context: receivedAt)

        #expect(actualLastModified.date == expected)
        #expect(actualIfModifiedSince.date == expected)
        #expect(actualIfUnmodifiedSince.date == expected)
        #expect(actualLastModified.fieldValue == expectedFieldValue)
        #expect(actualIfModifiedSince.fieldValue == expectedFieldValue)
        #expect(actualIfUnmodifiedSince.fieldValue == expectedFieldValue)
    }

    @Test("A date before 1900 is sent as Mon, 01 Jan 1900 00:00:00 GMT, and 1900-01-01 00:00:00 itself unchanged", arguments: [
        TimeInterval(-12_219_724_800), -62_167_219_200, -2_208_988_801, -2_208_988_800,
    ])
    func sendsBefore1900(secondsSince1970: TimeInterval) {
        let date = Date(timeIntervalSince1970: secondsSince1970)
        let expected = Date(timeIntervalSince1970: -2_208_988_800)
        let expectedFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"

        let actualLastModified = LastModified(date)
        let actualIfModifiedSince = IfModifiedSince(date)
        let actualIfUnmodifiedSince = IfUnmodifiedSince(date)

        #expect(actualLastModified.date == expected)
        #expect(actualIfModifiedSince.date == expected)
        #expect(actualIfUnmodifiedSince.date == expected)
        #expect(actualLastModified.fieldValue == expectedFieldValue)
        #expect(actualIfModifiedSince.fieldValue == expectedFieldValue)
        #expect(actualIfUnmodifiedSince.fieldValue == expectedFieldValue)
    }

    @Test("An RFC 850 year more than 50 years after receipt is the most recent past year with those digits")
    func rfc850Century() throws {
        // Received 2026-11-29; 77 is 1977, and 75 is 2075.
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected1977 = Date(timeIntervalSince1970: 226_627_200)
        let expected2075 = Date(timeIntervalSince1970: 3_342_643_200)

        let actual1977 = try LastModified("Tuesday, 08-Mar-77 00:00:00 GMT", context: receivedAt)
        let actual2075 = try LastModified("Wednesday, 04-Dec-75 00:00:00 GMT", context: receivedAt)

        #expect(actual1977.date == expected1977)
        #expect(actual2075.date == expected2075)
    }

    @Test("A value that is no HTTP-date throws MalformedHTTPDate", arguments: [
        "", "120", "sun, 06 Nov 1994 08:49:37 GMT", "Sun, 06 Nov 1994 08:49:37 UTC", "Sun, 06 Nov 1994 24:00:00 GMT",
        "Sun,  06 Nov 1994 08:49:37 GMT", "Thu, 29 Feb 2001 00:00:00 GMT", "Sunday, 06 Nov 1994 08:49:37 GMT", "Son, 06 Nov 1994 08:49:37 GMT",
    ])
    func malformed(fieldValue: String) {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        #expect(throws: MalformedHTTPDate()) { try LastModified(fieldValue, context: receivedAt) }
        #expect(throws: MalformedHTTPDate()) { try IfModifiedSince(fieldValue, context: receivedAt) }
        #expect(throws: MalformedHTTPDate()) { try IfUnmodifiedSince(fieldValue, context: receivedAt) }
    }

    @Test("A field with two dates, on two lines, throws, as the field is one HTTP-date")
    func twoDates() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let fields: HTTPFields = [
            .lastModified: "Sun, 06 Nov 1994 08:49:37 GMT", .lastModified: "Mon, 07 Nov 1994 08:49:37 GMT",
            .ifUnmodifiedSince: "Sun, 06 Nov 1994 08:49:37 GMT", .ifUnmodifiedSince: "Mon, 07 Nov 1994 08:49:37 GMT",
        ]

        #expect(throws: MalformedHTTPDate()) { try fields.value(LastModified.self, context: receivedAt) }
        #expect(throws: MalformedHTTPDate()) { try fields.value(IfUnmodifiedSince.self, context: receivedAt) }
    }

    @Test("A date is sent as an IMF-fixdate")
    func fieldValue() {
        let date = Date(timeIntervalSince1970: 784_111_777)
        let expected: String = "Sun, 06 Nov 1994 08:49:37 GMT"

        let actualLastModified = LastModified(date).fieldValue
        let actualIfModifiedSince = IfModifiedSince(date).fieldValue
        let actualIfUnmodifiedSince = IfUnmodifiedSince(date).fieldValue

        #expect(actualLastModified == expected)
        #expect(actualIfModifiedSince == expected)
        #expect(actualIfUnmodifiedSince == expected)
    }

    @Test("A date's fraction of a second is dropped, so the value is the instant it sends")
    func dropsFraction() throws {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let expected = Date(timeIntervalSince1970: 784_111_777)
        let sut = IfModifiedSince(Date(timeIntervalSince1970: 784_111_777.75))

        let actual = try IfModifiedSince(sut.fieldValue, context: receivedAt)

        #expect(sut.date == expected)
        #expect(actual == sut)
    }

    @Test("A date before 1900 becomes 1900-01-01 00:00:00 UTC, and one after 9999 becomes 9999-12-31 23:59:59 UTC")
    func clampsToRange() {
        let expectedEarliest = Date(timeIntervalSince1970: -2_208_988_800)
        let expectedLatest = Date(timeIntervalSince1970: 253_402_300_799)
        let expectedEarliestFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"
        let expectedLatestFieldValue: String = "Fri, 31 Dec 9999 23:59:59 GMT"

        let actualEarliest = LastModified(Date(timeIntervalSince1970: -1e15))
        let actualLatest = LastModified(Date(timeIntervalSince1970: 1e15))

        #expect(actualEarliest.date == expectedEarliest)
        #expect(actualLatest.date == expectedLatest)
        #expect(actualEarliest.fieldValue == expectedEarliestFieldValue)
        #expect(actualLatest.fieldValue == expectedLatestFieldValue)
    }

    @Test("The values name their fields")
    func fieldNames() {
        let expectedLastModified: HTTPField.Name = .lastModified
        let expectedIfModifiedSince: HTTPField.Name = .ifModifiedSince
        let expectedIfUnmodifiedSince: HTTPField.Name = .ifUnmodifiedSince

        #expect(LastModified.fieldName == expectedLastModified)
        #expect(IfModifiedSince.fieldName == expectedIfModifiedSince)
        #expect(IfUnmodifiedSince.fieldName == expectedIfUnmodifiedSince)
    }
}
