// The HTTP-date grammar (RFC 9110 §5.6.7) that every date field here reads with, through the Date
// field (OriginationDate): the three forms, the ranges of each part, RFC 850's two-digit year,
// dates RFC 5322 §3.3 has a sender floor to 1900, and the values the grammar refuses.

import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("HTTP-date")
struct HTTPDateTests {
    @Test("Wed, 21 Oct 2015 07:28:00 GMT parses as that date in each of the three forms", arguments: [
        "Wed, 21 Oct 2015 07:28:00 GMT", "Wednesday, 21-Oct-15 07:28:00 GMT", "Wed Oct 21 07:28:00 2015",
    ])
    func httpDate(fieldValue: String) throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: 1_445_412_480))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("RFC 9110's Sun, 06 Nov 1994 08:49:37 GMT parses as that date in each of the three forms", arguments: [
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994", "Sun Nov 06 08:49:37 1994",
    ])
    func rfc9110Example(fieldValue: String) throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: 784_111_777))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A date serializes as an IMF-fixdate, whichever form it was parsed from", arguments: [
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994",
    ])
    func httpDateFieldValue(fieldValue: String) throws {
        let expected = "Sun, 06 Nov 1994 08:49:37 GMT"
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let sut = try OriginationDate(fieldValue, context: receivedAt)

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("The first instant of 1900 and the last of 9999 parse, and the first of 0000 reads as 1900-01-01 00:00:00 UTC", arguments: [
        ("Sat, 01 Jan 0000 00:00:00 GMT", TimeInterval(-2_208_988_800)), ("Mon, 01 Jan 1900 00:00:00 GMT", -2_208_988_800),
        ("Fri, 31 Dec 9999 23:59:59 GMT", 253_402_300_799),
        ("Thu, 01 Jan 1970 00:00:00 GMT", 0), ("Wed, 31 Dec 1969 23:59:59 GMT", -1),
    ])
    func httpDateRange(fieldValue: String, secondsSince1970: TimeInterval) throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: secondsSince1970))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A day name that isn't the date's weekday parses as the date, in each of the three forms", arguments: [
        "Thu, 21 Oct 2015 07:28:00 GMT", "Thursday, 21-Oct-15 07:28:00 GMT", "Thu Oct 21 07:28:00 2015",
        "Sun, 21 Oct 2015 07:28:00 GMT", "Sunday, 21-Oct-15 07:28:00 GMT", "Sat Oct 21 07:28:00 2015",
    ])
    func wrongWeekday(fieldValue: String) throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: 1_445_412_480))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A date parsed with the wrong day name serializes with the date's weekday")
    func wrongWeekdaySerializesRightWeekday() throws {
        let expected = "Wed, 21 Oct 2015 07:28:00 GMT"
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let sut = try OriginationDate("Mon, 21 Oct 2015 07:28:00 GMT", context: receivedAt)

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("Any four-digit year parses, as RFC 9110 §5.6.7 has year = 4DIGIT, and a year before 1900 reads as 1900-01-01 00:00:00 UTC", arguments: [
        ("Sat, 01 Jan 0000 00:00:00 GMT", TimeInterval(-2_208_988_800)), ("Sat Jan  1 00:00:00 0000", -2_208_988_800),
        ("Sun, 31 Dec 1899 23:59:59 GMT", -2_208_988_800), ("Sun Dec 31 23:59:59 1899", -2_208_988_800),
        ("Mon, 01 Jan 1900 00:00:00 GMT", -2_208_988_800), ("Mon Jan  1 00:00:00 1900", -2_208_988_800),
        ("Fri, 31 Dec 9999 23:59:59 GMT", 253_402_300_799), ("Fri Dec 31 23:59:59 9999", 253_402_300_799),
    ])
    func fourDigitYears(fieldValue: String, secondsSince1970: TimeInterval) throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: secondsSince1970))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A date before 1900, as an IMF-fixdate or asctime, parses and reads as 1900-01-01 00:00:00 UTC", arguments: [
        "Sun, 10 Oct 1582 00:00:00 GMT", "Sun Oct 10 00:00:00 1582", "Sat Jan  1 00:00:00 0000",
    ])
    func parsesBefore1900(fieldValue: String) throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: -2_208_988_800))
        let expectedFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual == expected)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A date before 1900 is sent as Mon, 01 Jan 1900 00:00:00 GMT, and 1900-01-01 00:00:00 itself unchanged", arguments: [
        TimeInterval(-12_219_724_800), -62_167_219_200, -2_208_988_801, -2_208_988_800,
    ])
    func sendsBefore1900(secondsSince1970: TimeInterval) {
        let expected: String = "Mon, 01 Jan 1900 00:00:00 GMT"
        let sut = OriginationDate(Date(timeIntervalSince1970: secondsSince1970))

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("Days, hours, minutes and seconds parse at both ends of their ranges", arguments: [
        ("Thu, 01 Oct 2015 00:00:00 GMT", TimeInterval(1_443_657_600)), ("Sat, 31 Oct 2015 23:59:59 GMT", 1_446_335_999),
        ("Thu, 30 Apr 2015 00:00:00 GMT", 1_430_352_000), ("Thu, 29 Feb 2024 00:00:00 GMT", 1_709_164_800),
        ("Tue, 29 Feb 2000 12:00:00 GMT", 951_825_600), ("Wed, 28 Feb 2024 00:00:00 GMT", 1_709_078_400),
    ])
    func fieldBoundaries(fieldValue: String, secondsSince1970: TimeInterval) throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: secondsSince1970))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A leap second, 23:59:60, parses as the next day's 00:00:00")
    func leapSecond() throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: 1_483_228_800))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try OriginationDate("Sat, 31 Dec 2016 23:59:60 GMT", context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A date past 9999-12-31 23:59:59, through a leap second, throws MalformedHTTPDate")
    func leapSecondPastLastYear() {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        #expect(throws: MalformedHTTPDate()) { try OriginationDate("Fri, 31 Dec 9999 23:59:60 GMT", context: receivedAt) }
    }

    // MARK: RFC 850's two-digit year

    @Test("An RFC 850 year up to 50 years after receipt is in the future, and one further is a century earlier", arguments: [
        ("Friday, 29-Nov-75 00:00:00 GMT", TimeInterval(3_342_211_200)), // 49 years after: 2075
        ("Sunday, 29-Nov-76 00:00:00 GMT", 3_373_833_600), // exactly 50 years after: 2076
        ("Monday, 29-Nov-76 00:00:01 GMT", 218_073_601), // a second more than 50 years after: 1976
        ("Tuesday, 29-Nov-77 00:00:00 GMT", 249_609_600), // 51 years after: 1977
        ("Sunday, 29-Nov-26 00:00:00 GMT", 1_795_910_400), // the moment received: 2026
    ])
    func twoDigitYear(fieldValue: String, secondsSince1970: TimeInterval) throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: secondsSince1970))
        // 2026-11-29 00:00:00 UTC.
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try OriginationDate(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("An RFC 850 date whose year falls outside 0000 through 9999 throws MalformedHTTPDate, however far the receipt date is", arguments: [
        TimeInterval(-62_200_000_000), 1e300, -1e300, .infinity, -.infinity, .nan,
    ])
    func twoDigitYearOutOfRange(receivedAtSecondsSince1970: TimeInterval) {
        let receivedAt = Date(timeIntervalSince1970: receivedAtSecondsSince1970)

        #expect(throws: MalformedHTTPDate()) { try OriginationDate("Sunday, 06-Nov-94 08:49:37 GMT", context: receivedAt) }
    }

    @Test("Only an RFC 850 date reads the receipt date", arguments: [TimeInterval(0), 1e300, -1e300, .nan])
    func receivedAtIgnored(receivedAtSecondsSince1970: TimeInterval) throws {
        let expected = OriginationDate(Date(timeIntervalSince1970: 784_111_777))
        let receivedAt = Date(timeIntervalSince1970: receivedAtSecondsSince1970)

        let actual = try OriginationDate("Sun, 06 Nov 1994 08:49:37 GMT", context: receivedAt)

        #expect(actual == expected)
    }

    // MARK: Malformed values

    @Test("A malformed value throws MalformedHTTPDate", arguments: [
        // Empty and whitespace only.
        "", " ", "\t", "  \t ",
        // Seconds with a sign, a decimal point, another base, other characters or other digits.
        "+120", "-120", "-0", "1.5", "120.", "0x10", "0b1", "1e3", "12a", "1 20", "120 seconds", "١٢٠", "１２０",
        // Whitespace that isn't OWS.
        "120\n", "\r\n120", "Wed, 21 Oct 2015 07:28:00 GMT\n",
        // Wrong day names: the long form in an IMF-fixdate or asctime, the short in an RFC 850 date, lowercase, capitals, no name.
        "Wednesday, 21 Oct 2015 07:28:00 GMT", "Wed, 21-Oct-15 07:28:00 GMT", "Wednesday Oct 21 07:28:00 2015",
        "wed, 21 Oct 2015 07:28:00 GMT", "WED, 21 Oct 2015 07:28:00 GMT", "Wen, 21 Oct 2015 07:28:00 GMT",
        "Wensday, 21-Oct-15 07:28:00 GMT", "wednesday, 21-Oct-15 07:28:00 GMT",
        // Wrong month names.
        "Wed, 21 Okt 2015 07:28:00 GMT", "Wed, 21 oct 2015 07:28:00 GMT", "Wed, 21 OCT 2015 07:28:00 GMT",
        "Wed, 21 October 2015 07:28:00 GMT", "Wednesday, 21-Okt-15 07:28:00 GMT", "Wed Okt 21 07:28:00 2015",
        // Days that don't exist in their month.
        "Sat, 00 Oct 2015 07:28:00 GMT", "Sun, 32 Oct 2015 07:28:00 GMT", "Fri, 31 Apr 2015 00:00:00 GMT",
        "Fri, 30 Feb 2024 00:00:00 GMT", "Wed, 29 Feb 2023 00:00:00 GMT", "Thu, 29 Feb 1900 00:00:00 GMT",
        "Friday, 30-Feb-24 00:00:00 GMT", "Wed Feb 29 00:00:00 2023",
        // Times out of range.
        "Wed, 21 Oct 2015 24:00:00 GMT", "Wed, 21 Oct 2015 07:60:00 GMT", "Wed, 21 Oct 2015 07:28:61 GMT",
        "Wed, 21 Oct 2015 07:28:99 GMT", "Wed, 21 Oct 2015 07:28:60 GMT", "Wed, 21 Oct 2015 23:58:60 GMT",
        "Wed, 21 Oct 2015 22:59:60 GMT", "Wed Oct 21 24:00:00 2015", "Wednesday, 21-Oct-15 07:60:00 GMT",
        // GMT in another case, missing or replaced.
        "Wed, 21 Oct 2015 07:28:00 gmt", "Wed, 21 Oct 2015 07:28:00 Gmt", "Wed, 21 Oct 2015 07:28:00",
        "Wed, 21 Oct 2015 07:28:00 UTC", "Wed, 21 Oct 2015 07:28:00 +0000", "Wednesday, 21-Oct-15 07:28:00",
        "Wednesday, 21-Oct-15 07:28:00 gmt", "Wed Oct 21 07:28:00 2015 GMT",
        // Trailing text.
        "Wed, 21 Oct 2015 07:28:00 GMTX", "Wed, 21 Oct 2015 07:28:00 GMT x", "Wed Oct 21 07:28:00 20150",
        "120,", "Wednesday, 21-Oct-15 07:28:00 GMT,",
        // Wrong separators and digit counts.
        "Wed 21 Oct 2015 07:28:00 GMT", "Wed,21 Oct 2015 07:28:00 GMT", "Wed,  21 Oct 2015 07:28:00 GMT",
        "Wed, 21-Oct-2015 07:28:00 GMT", "Wed, 21 Oct 2015 07.28.00 GMT", "Wed, 21 Oct 2015 07:28 GMT",
        "Wed, 21 Oct 2015  07:28:00 GMT", "Wed, 21 Oct 2015 07:28:00  GMT", "Wed, 21\tOct 2015 07:28:00 GMT",
        "Thu, 1 Oct 2015 00:00:00 GMT", "Wed, 21 Oct 15 07:28:00 GMT", "Wed, 21 Oct 02015 07:28:00 GMT",
        "Wed, 21 Oct 2015 7:28:00 GMT", "Wednesday, 21 Oct 15 07:28:00 GMT", "Wednesday,21-Oct-15 07:28:00 GMT",
        "Wednesday, 21-Oct-2015 07:28:00 GMT", "Wednesday, 21-Oct-5 07:28:00 GMT", "Sun Nov 6 08:49:37 1994",
        "Sun Nov   6 08:49:37 1994", "Sun, Nov  6 08:49:37 1994", "Sun Nov  6 08:49:37 94", "Sun  Nov  6 08:49:37 1994",
        "Sun Nov  6 08:49:37  1994", "Sun Nov 6  08:49:37 1994",
        // Not a date at all.
        "Wed", "Wed,", "Wed, ", "GMT", "Soon", ",", "Wed, 21 Oct",
    ])
    func malformed(fieldValue: String) {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        #expect(throws: MalformedHTTPDate()) { try OriginationDate(fieldValue, context: receivedAt) }
    }

    // MARK: Serialization bounds

    @Test("An HTTP-date drops its fraction of a second, rounding down", arguments: [
        (TimeInterval(0.9), "Thu, 01 Jan 1970 00:00:00 GMT"), (-0.5, "Wed, 31 Dec 1969 23:59:59 GMT"),
        (1_445_412_480.999, "Wed, 21 Oct 2015 07:28:00 GMT"),
    ])
    func fractionalSeconds(secondsSince1970: TimeInterval, expected: String) {
        let sut = OriginationDate(Date(timeIntervalSince1970: secondsSince1970))

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("An HTTP-date before 1900 serializes as 1900-01-01 00:00:00 UTC, and one after 9999 as 9999-12-31 23:59:59 UTC", arguments: [
        (TimeInterval(-2_208_988_801), "Mon, 01 Jan 1900 00:00:00 GMT"), (-62_167_219_201, "Mon, 01 Jan 1900 00:00:00 GMT"),
        (-1e300, "Mon, 01 Jan 1900 00:00:00 GMT"), (-.infinity, "Mon, 01 Jan 1900 00:00:00 GMT"),
        (.nan, "Mon, 01 Jan 1900 00:00:00 GMT"),
        (253_402_300_800, "Fri, 31 Dec 9999 23:59:59 GMT"), (1e300, "Fri, 31 Dec 9999 23:59:59 GMT"),
        (.infinity, "Fri, 31 Dec 9999 23:59:59 GMT"),
    ])
    func serializationBounds(secondsSince1970: TimeInterval, expected: String) {
        let sut = OriginationDate(Date(timeIntervalSince1970: secondsSince1970))

        let actual = sut.fieldValue

        #expect(actual == expected)
    }
}
