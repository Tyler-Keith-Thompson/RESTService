import Foundation
import HTTPTypes
import RESTService
import Testing

@Suite("RetryAfter")
struct RetryAfterTests {
    // MARK: Delay-seconds

    @Test("120 parses as 120 delay-seconds")
    func delaySeconds() throws {
        let expected = RetryAfter.delaySeconds(120)
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter("120", context: receivedAt)

        #expect(actual == expected)
    }

    @Test("Delay-seconds spans 0 through 2^31, leading zeros allowed", arguments: [
        ("0", UInt64(0)), ("1", 1), ("000120", 120), ("2147483647", 2_147_483_647), ("2147483648", 2_147_483_648), ("002147483648", 2_147_483_648),
    ])
    func delaySecondsBoundaries(fieldValue: String, seconds: UInt64) throws {
        let expected = RetryAfter.delaySeconds(seconds)
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("Delay-seconds past 2^31 reads as 2^31, as RFC 9111 §1.2.2 reads delta-seconds too large to represent", arguments: [
        "2147483649", "21474836480", "18446744073709551615", "18446744073709551616", "99999999999999999999", "184467440737095516150",
    ])
    func delaySecondsOverflow(fieldValue: String) throws {
        let expected = RetryAfter.delaySeconds(2_147_483_648)
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("Digits past 2^31 followed by a non-digit throw MalformedRetryAfter", arguments: ["2147483649x", "18446744073709551616x", "99999999999999999999.5"])
    func delaySecondsOverflowThenMalformed(fieldValue: String) {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        #expect(throws: MalformedRetryAfter()) { try RetryAfter(fieldValue, context: receivedAt) }
    }

    @Test("Spaces and tabs around the value are ignored", arguments: [" 120", "120 ", "\t120\t", " \t 120 \t "])
    func optionalWhitespace(fieldValue: String) throws {
        let expected = RetryAfter.delaySeconds(120)
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("Delay-seconds serializes in decimal without leading zeros", arguments: [(UInt64(0), "0"), (120, "120"), (.max, "18446744073709551615")])
    func delaySecondsFieldValue(seconds: UInt64, expected: String) {
        let sut = RetryAfter.delaySeconds(seconds)

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    // MARK: HTTP-date

    @Test("Wed, 21 Oct 2015 07:28:00 GMT parses as that date in each of the three forms", arguments: [
        "Wed, 21 Oct 2015 07:28:00 GMT", "Wednesday, 21-Oct-15 07:28:00 GMT", "Wed Oct 21 07:28:00 2015",
    ])
    func httpDate(fieldValue: String) throws {
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: 1_445_412_480))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("RFC 9110's Sun, 06 Nov 1994 08:49:37 GMT parses as that date in each of the three forms", arguments: [
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994", "Sun Nov 06 08:49:37 1994",
    ])
    func rfc9110Example(fieldValue: String) throws {
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: 784_111_777))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("An HTTP-date serializes as an IMF-fixdate, whichever form it was parsed from", arguments: [
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994",
    ])
    func httpDateFieldValue(fieldValue: String) throws {
        let expected = "Sun, 06 Nov 1994 08:49:37 GMT"
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let sut = try RetryAfter(fieldValue, context: receivedAt)

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("The first instant of 1900 and the last of 9999 parse, and the first of 0000 reads as 1900-01-01 00:00:00 UTC", arguments: [
        ("Sat, 01 Jan 0000 00:00:00 GMT", TimeInterval(-2_208_988_800)), ("Mon, 01 Jan 1900 00:00:00 GMT", -2_208_988_800),
        ("Fri, 31 Dec 9999 23:59:59 GMT", 253_402_300_799),
        ("Thu, 01 Jan 1970 00:00:00 GMT", 0), ("Wed, 31 Dec 1969 23:59:59 GMT", -1),
    ])
    func httpDateRange(fieldValue: String, secondsSince1970: TimeInterval) throws {
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: secondsSince1970))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A day name that isn't the date's weekday parses as the date, in each of the three forms", arguments: [
        "Thu, 21 Oct 2015 07:28:00 GMT", "Thursday, 21-Oct-15 07:28:00 GMT", "Thu Oct 21 07:28:00 2015",
        "Sun, 21 Oct 2015 07:28:00 GMT", "Sunday, 21-Oct-15 07:28:00 GMT", "Sat Oct 21 07:28:00 2015",
    ])
    func wrongWeekday(fieldValue: String) throws {
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: 1_445_412_480))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A date parsed with the wrong day name serializes with the date's weekday")
    func wrongWeekdaySerializesRightWeekday() throws {
        let expected = "Wed, 21 Oct 2015 07:28:00 GMT"
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let sut = try RetryAfter("Mon, 21 Oct 2015 07:28:00 GMT", context: receivedAt)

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
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: secondsSince1970))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A date before 1900, as an IMF-fixdate or asctime, parses and reads as 1900-01-01 00:00:00 UTC", arguments: [
        "Sun, 10 Oct 1582 00:00:00 GMT", "Sun Oct 10 00:00:00 1582", "Sat Jan  1 00:00:00 0000",
    ])
    func parsesBefore1900(fieldValue: String) throws {
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: -2_208_988_800))
        let expectedFieldValue: String = "Mon, 01 Jan 1900 00:00:00 GMT"
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
        #expect(actual.fieldValue == expectedFieldValue)
    }

    @Test("A date before 1900 is sent as Mon, 01 Jan 1900 00:00:00 GMT, and 1900-01-01 00:00:00 itself unchanged", arguments: [
        TimeInterval(-12_219_724_800), -62_167_219_200, -2_208_988_801, -2_208_988_800,
    ])
    func sendsBefore1900(secondsSince1970: TimeInterval) {
        let expected: String = "Mon, 01 Jan 1900 00:00:00 GMT"
        let sut = RetryAfter.httpDate(Date(timeIntervalSince1970: secondsSince1970))

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    @Test("Days, hours, minutes and seconds parse at both ends of their ranges", arguments: [
        ("Thu, 01 Oct 2015 00:00:00 GMT", TimeInterval(1_443_657_600)), ("Sat, 31 Oct 2015 23:59:59 GMT", 1_446_335_999),
        ("Thu, 30 Apr 2015 00:00:00 GMT", 1_430_352_000), ("Thu, 29 Feb 2024 00:00:00 GMT", 1_709_164_800),
        ("Tue, 29 Feb 2000 12:00:00 GMT", 951_825_600), ("Wed, 28 Feb 2024 00:00:00 GMT", 1_709_078_400),
    ])
    func fieldBoundaries(fieldValue: String, secondsSince1970: TimeInterval) throws {
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: secondsSince1970))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A leap second, 23:59:60, parses as the next day's 00:00:00")
    func leapSecond() throws {
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: 1_483_228_800))
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter("Sat, 31 Dec 2016 23:59:60 GMT", context: receivedAt)

        #expect(actual == expected)
    }

    @Test("A date past 9999-12-31 23:59:59, through a leap second, throws MalformedRetryAfter")
    func leapSecondPastLastYear() {
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        #expect(throws: MalformedRetryAfter()) { try RetryAfter("Fri, 31 Dec 9999 23:59:60 GMT", context: receivedAt) }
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
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: secondsSince1970))
        // 2026-11-29 00:00:00 UTC.
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }

    @Test("An RFC 850 date whose year falls outside 0000 through 9999 throws MalformedRetryAfter, however far the receipt date is", arguments: [
        TimeInterval(-62_200_000_000), 1e300, -1e300, .infinity, -.infinity, .nan,
    ])
    func twoDigitYearOutOfRange(receivedAtSecondsSince1970: TimeInterval) {
        let receivedAt = Date(timeIntervalSince1970: receivedAtSecondsSince1970)

        #expect(throws: MalformedRetryAfter()) { try RetryAfter("Sunday, 06-Nov-94 08:49:37 GMT", context: receivedAt) }
    }

    @Test("Only an RFC 850 date reads the receipt date", arguments: [TimeInterval(0), 1e300, -1e300, .nan])
    func receivedAtIgnored(receivedAtSecondsSince1970: TimeInterval) throws {
        let expected = RetryAfter.httpDate(Date(timeIntervalSince1970: 784_111_777))
        let receivedAt = Date(timeIntervalSince1970: receivedAtSecondsSince1970)

        let actual = try RetryAfter("Sun, 06 Nov 1994 08:49:37 GMT", context: receivedAt)

        #expect(actual == expected)
    }

    // MARK: Malformed values

    @Test("A malformed value throws MalformedRetryAfter", arguments: [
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

        #expect(throws: MalformedRetryAfter()) { try RetryAfter(fieldValue, context: receivedAt) }
    }

    // MARK: Serialization bounds

    @Test("An HTTP-date drops its fraction of a second, rounding down", arguments: [
        (TimeInterval(0.9), "Thu, 01 Jan 1970 00:00:00 GMT"), (-0.5, "Wed, 31 Dec 1969 23:59:59 GMT"),
        (1_445_412_480.999, "Wed, 21 Oct 2015 07:28:00 GMT"),
    ])
    func fractionalSeconds(secondsSince1970: TimeInterval, expected: String) {
        let sut = RetryAfter.httpDate(Date(timeIntervalSince1970: secondsSince1970))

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
        let sut = RetryAfter.httpDate(Date(timeIntervalSince1970: secondsSince1970))

        let actual = sut.fieldValue

        #expect(actual == expected)
    }

    // MARK: Delay

    @Test("Delay-seconds is that many seconds after any date", arguments: [UInt64(0), 120, 2_147_483_648])
    func delayOfDelaySeconds(seconds: UInt64) {
        let expected = Duration.seconds(seconds)
        let sut = RetryAfter.delaySeconds(seconds)
        let date = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = sut.delay(after: date)

        #expect(actual == expected)
    }

    @Test("An HTTP-date is its distance after the date, and zero when it isn't after it", arguments: [
        (TimeInterval(1_445_412_480), TimeInterval(1_445_412_420), Duration.seconds(60)),
        (1_445_412_480, 1_445_412_479.75, .milliseconds(250)),
        (1_445_412_480, 1_445_412_480, .zero),
        (1_445_412_480, 1_445_412_481, .zero),
        (1_445_412_480, 1_795_910_400, .zero),
        (1_445_412_480, .nan, .zero),
        (1_445_412_480, -.infinity, .seconds(2_147_483_648)),
        (253_402_300_799, 0, .seconds(2_147_483_648)),
        (2_147_483_648, 0, .seconds(2_147_483_648)),
        (2_147_483_648.5, 0, .seconds(2_147_483_648)),
        (2_147_483_647.5, 0, .milliseconds(2_147_483_647_500)),
    ])
    func delayOfHTTPDate(retrySecondsSince1970: TimeInterval, dateSecondsSince1970: TimeInterval, expected: Duration) {
        let sut = RetryAfter.httpDate(Date(timeIntervalSince1970: retrySecondsSince1970))
        let date = Date(timeIntervalSince1970: dateSecondsSince1970)

        let actual = sut.delay(after: date)

        #expect(actual == expected)
    }

    @Test("Delay-seconds past 2^31 waits 2^31 seconds", arguments: [UInt64(2_147_483_649), .max])
    func delayOfDelaySecondsPastBound(seconds: UInt64) {
        let expected = Duration.seconds(2_147_483_648)
        let sut = RetryAfter.delaySeconds(seconds)
        let date = Date(timeIntervalSince1970: 1_795_910_400)

        let actual = sut.delay(after: date)

        #expect(actual == expected)
    }

    // ContinuousClock.sleep(for:) traps on a Duration whose seconds don't fit an Int64, as
    // `.seconds(UInt64.max)` did; sleeping one here would wait for years, so the test checks the
    // Duration a clock's deadline is built from instead.
    @Test("The longest wait any Retry-After gives fits a ContinuousClock's deadline in nanoseconds", arguments: [
        "99999999999999999999", "18446744073709551615", "Fri, 31 Dec 9999 23:59:59 GMT",
    ])
    func longestDelayFitsContinuousClock(fieldValue: String) throws {
        let expectedBound = Duration.seconds(2_147_483_648)
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let sut = try RetryAfter(fieldValue, context: receivedAt)

        let actual = sut.delay(after: receivedAt)

        #expect(actual <= expectedBound)
        let deadline = ContinuousClock.now.advanced(by: actual)
        let untilDeadline = ContinuousClock.now.duration(to: deadline)
        let nanoseconds = untilDeadline.components.seconds.multipliedReportingOverflow(by: 1_000_000_000)
        #expect(!nanoseconds.overflow)
    }

    @Test("A response's Retry-After field parses through HTTPField.Name.retryAfter")
    func fromResponseFields() throws {
        let expected = RetryAfter.delaySeconds(120)
        let fields: HTTPFields = [.retryAfter: "120"]
        let receivedAt = Date(timeIntervalSince1970: 1_795_910_400)
        let fieldValue = try #require(fields[.retryAfter])

        let actual = try RetryAfter(fieldValue, context: receivedAt)

        #expect(actual == expected)
    }
}
