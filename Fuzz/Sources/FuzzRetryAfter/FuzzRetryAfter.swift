// RetryAfter's parser against a model. Each input is one of three kinds of field value: tokens
// strung together from the grammar's pieces (digits, day and month names, GMT in two cases, the
// separators, other whitespace and stray characters), an HTTP-date in one of its three forms built
// from fields that may each be out of range (a year past 9999, month names that don't exist, day
// 0 or 32, hour 24, minute and second 60 and 61), perhaps under another weekday's name, and received at a chosen
// instant, or such a date with one byte inserted, replaced or removed.
//
// For any value, whatever it is: a value that is digits alone (around spaces and tabs) parses as
// the standard library's UInt64 reads it capped at 2^31 (RFC 9111 §1.2.2), or as 2^31 when that is
// nil; a value with nothing but
// spaces and tabs throws; a parsed date is a whole second from 1900-01-01 00:00:00 through
// 9999-12-31 23:59:59 UTC, the years RFC 5322 §3.3 lets a sender write; and
// serializing a parsed value then parsing that gives the same value back, its date as a 29-byte
// IMF-fixdate. For a built date, it parses exactly when a naive reference says it is valid (the
// month and day exist, the time is in range or 23:59:60, and the year, RFC 850's chosen by walking
// back from 50 years after receipt, is 0000 through 9999; the day name may be any of the form's,
// as RFC 9110 §5.6.7 has a recipient be robust), and then to the instant the reference counts day
// by day from 0000-01-01, or 1900-01-01 00:00:00 UTC when that is earlier, whichever day name it
// was written with. delay(after:) never traps, is never negative and never longer than 2^31 seconds, from the receipt date or any other. Every
// value also parses as a Date field (OriginationDate) and as an Expires field, which share the
// HTTP-date grammar: exactly when it parses as a Retry-After HTTP-date, to the same instant, so a
// built date's is the reference's, and each serializes and parses back to itself. Nothing may trap.

import Foundation
import FuzzSupport
import RESTService

@main
enum FuzzRetryAfter {
    static func main() {
        runFuzzer(fuzz)
    }

    static let tokens = [
        "0", "1", "2", "5", "9", "00", "12", "59", "60", "99", "1994", "18446744073709551615", "Sun", "Sunday", "Wed",
        "Wednesday", "Nov", "Feb", "Okt", "GMT", "gmt", ", ", ",", " ", "  ", "\t", "-", ":", "+", ".", "\n", "x", "é",
    ]
    static let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let longDayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    // A name that is no month on either side, so months 0 and 13 are malformed.
    static let monthNames = ["Jnu", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec", "Okt"]
    static let earliest: Int64 = -62_167_219_200
    // 1900-01-01 00:00:00 UTC: a date before it reads as it (RFC 5322 §3.3's "any numeric year 1900
    // or later"), so a parsed date is one the field can send.
    static let earliestGenerated: Int64 = -2_208_988_800
    static let latest: Int64 = 253_402_300_799

    static func fuzz(_ input: inout FuzzInput) {
        let receivedYear = Int64(input.byte() * 40 + input.int(below: 40))
        let received = Fields(year: receivedYear, month: Int64(input.int(in: 1 ... 12)), day: Int64(input.int(in: 1 ... 28)), hour: Int64(input.int(in: 0 ... 23)), minute: Int64(input.int(in: 0 ... 59)), second: Int64(input.int(in: 0 ... 59)))
        let receivedAt = Date(timeIntervalSince1970: TimeInterval(received.naiveSecondsSince1970))
        switch input.int(below: 3) {
        case 0:
            let fieldValue = (0 ..< input.int(in: 0 ... 12)).map { _ in tokens[input.int(below: tokens.count)] }.joined()
            checkAnyValue(fieldValue, receivedAt: receivedAt)
        case 1:
            let (fieldValue, expected) = builtDate(&input, received: received)
            let actual = checkAnyValue(fieldValue, receivedAt: receivedAt)
            check(actual == expected, "\(fieldValue.debugDescription) received at \(received) parsed as \(String(describing: actual)), expected \(String(describing: expected))")
        default:
            var bytes = Array(builtDate(&input, received: received).fieldValue.utf8)
            let position = input.int(below: bytes.count + 1)
            switch input.int(below: 3) {
            case 0: bytes.insert(UInt8(input.byte()), at: position)
            case 1 where position < bytes.count: bytes[position] = UInt8(input.byte())
            default: if position < bytes.count { bytes.remove(at: position) }
            }
            checkAnyValue(String(decoding: bytes, as: UTF8.self), receivedAt: receivedAt)
        }
    }

    /// Checks the properties every value has, and returns what it parsed as.
    @discardableResult
    static func checkAnyValue(_ fieldValue: String, receivedAt: Date) -> RetryAfter? {
        let actual = try? RetryAfter(fieldValue, context: receivedAt)
        checkDateFields(fieldValue, receivedAt: receivedAt, retryAfter: actual)
        let trimmed = String(fieldValue.drop { $0 == " " || $0 == "\t" }.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
        if trimmed.isEmpty {
            check(actual == nil, "\(fieldValue.debugDescription) is only whitespace but parsed as \(String(describing: actual))")
        }
        if !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy({ ("0" ... "9").contains($0) }) {
            let expected = RetryAfter.delaySeconds(min(UInt64(trimmed) ?? .max, 2_147_483_648))
            check(actual == expected, "\(fieldValue.debugDescription) parsed as \(String(describing: actual)), expected \(String(describing: expected))")
        }
        guard let actual else { return nil }
        if case .httpDate(let date) = actual {
            let seconds = date.timeIntervalSince1970
            check(seconds.rounded(.down) == seconds && (TimeInterval(earliestGenerated) ... TimeInterval(latest)).contains(seconds), "\(fieldValue.debugDescription) parsed as \(date.timeIntervalSince1970), outside the range or not whole")
            check(actual.fieldValue.utf8.count == 29, "\(actual.fieldValue.debugDescription) is no IMF-fixdate")
        } else {
            check(!trimmed.isEmpty && trimmed.unicodeScalars.allSatisfy { ("0" ... "9").contains($0) }, "\(fieldValue.debugDescription) parsed as \(actual) but isn't digits")
        }
        let reparsed = try? RetryAfter(actual.fieldValue, context: receivedAt)
        check(reparsed == actual, "\(fieldValue.debugDescription) parsed as \(actual), whose \(actual.fieldValue.debugDescription) parsed as \(String(describing: reparsed))")
        for start in [receivedAt, Date(timeIntervalSince1970: TimeInterval(earliest)), .distantPast] {
            let delay = actual.delay(after: start)
            check(delay >= .zero, "\(actual) gave a negative delay after \(start)")
            check(delay <= .seconds(2_147_483_648), "\(actual) gave \(delay) after \(start), past 2^31 seconds")
        }
        return actual
    }

    /// Checks that `fieldValue` parses as a `Date` field and as an `Expires` field exactly when it
    /// parses as a `Retry-After` HTTP-date, to the same instant, and that each parsed value
    /// serializes and parses back to itself; a built date's `Retry-After` is checked against the
    /// reference, so these are too.
    static func checkDateFields(_ fieldValue: String, receivedAt: Date, retryAfter: RetryAfter?) {
        let expectedDate: Date? = if case .httpDate(let date) = retryAfter { date } else { nil }
        let actual = try? OriginationDate(fieldValue, context: receivedAt)
        let expected = expectedDate.map(OriginationDate.init)
        check(actual == expected, "\(fieldValue.debugDescription) received at \(receivedAt) parsed as the Date field \(String(describing: actual)), expected \(String(describing: expected))")
        let actualExpires = try? Expires(fieldValue, context: receivedAt)
        let expectedExpires = expectedDate.map(Expires.init)
        check(actualExpires == expectedExpires, "\(fieldValue.debugDescription) received at \(receivedAt) parsed as the Expires field \(String(describing: actualExpires)), expected \(String(describing: expectedExpires))")
        if let actual {
            let reparsed = try? OriginationDate(actual.fieldValue, context: receivedAt)
            check(reparsed == actual, "the Date field \(fieldValue.debugDescription) parsed as \(actual), whose \(actual.fieldValue.debugDescription) parsed as \(String(describing: reparsed))")
        }
        if let actualExpires {
            let reparsed = try? Expires(actualExpires.fieldValue, context: receivedAt)
            check(reparsed == actualExpires, "the Expires field \(fieldValue.debugDescription) parsed as \(actualExpires), whose \(actualExpires.fieldValue.debugDescription) parsed as \(String(describing: reparsed))")
        }
    }

    /// An HTTP-date in a form the input picks, from fields that may be out of range, and what the
    /// naive reference says it parses as.
    static func builtDate(_ input: inout FuzzInput, received: Fields) -> (fieldValue: String, expected: RetryAfter?) {
        var fields = Fields(
            year: Int64(input.byte() * 40 + input.int(below: 40)), month: Int64(input.int(in: 0 ... 13)), day: Int64(input.int(in: 0 ... 32)),
            hour: Int64(input.int(in: 0 ... 25)), minute: Int64(input.int(in: 0 ... 61)), second: Int64(input.int(in: 0 ... 61))
        )
        let form = input.int(below: 3)
        let lastTwoDigits = fields.year % 100
        if form == 1 { fields.year = fields.naiveYear(endingIn: lastTwoDigits, received: received) }
        // Mostly the real weekday, else any; both parse to the same instant.
        let wrongWeekday = input.int(below: 4) == 0 ? input.int(below: 7) : nil
        let weekday = wrongWeekday ?? fields.naiveWeekday
        let time = "\(padded(fields.hour, 2)):\(padded(fields.minute, 2)):\(padded(fields.second, 2))"
        let month = monthNames[Int(fields.month)]
        let fieldValue = switch form {
        case 0: "\(dayNames[weekday]), \(padded(fields.day, 2)) \(month) \(padded(fields.year, 4)) \(time) GMT"
        case 1: "\(longDayNames[weekday]), \(padded(fields.day, 2))-\(month)-\(padded(lastTwoDigits, 2)) \(time) GMT"
        default: "\(dayNames[weekday]) \(month) \(fields.day < 10 && input.int(below: 2) == 0 ? " \(fields.day)" : padded(fields.day, 2)) \(time) \(padded(fields.year, 4))"
        }
        let isLeapSecond = fields.second == 60 && fields.hour == 23 && fields.minute == 59
        let isValid = (1 ... 12).contains(fields.month)
            && (1 ... fields.naiveDaysInMonth).contains(fields.day)
            && fields.hour <= 23 && fields.minute <= 59 && (fields.second <= 59 || isLeapSecond)
            && (0 ... 9999).contains(fields.year)
        guard isValid else { return (fieldValue, nil) }
        var folded = fields
        folded.second = min(fields.second, 59)
        let seconds = folded.naiveSecondsSince1970 + (isLeapSecond ? 1 : 0)
        guard seconds <= latest else { return (fieldValue, nil) }
        return (fieldValue, .httpDate(Date(timeIntervalSince1970: TimeInterval(max(seconds, earliestGenerated)))))
    }

    static func padded(_ value: Int64, _ width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
}

/// A date's fields, unchecked, with the naive reference's arithmetic: days counted one year and
/// one month at a time from 0000-01-01, a Saturday.
struct Fields: CustomStringConvertible {
    var year, month, day, hour, minute, second: Int64

    var description: String { "\(year)-\(month)-\(day) \(hour):\(minute):\(second)" }

    static func isLeapYear(_ year: Int64) -> Bool {
        if year % 400 == 0 { return true }
        if year % 100 == 0 { return false }
        return year % 4 == 0
    }

    static func daysInMonth(_ month: Int64, of year: Int64) -> Int64 {
        [31, isLeapYear(year) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][Int(month) - 1]
    }

    var naiveDaysInMonth: Int64 { (1 ... 12).contains(month) ? Self.daysInMonth(month, of: year) : 0 }

    /// Days from 0000-01-01; meaningful only for a year of 0 or more and a month 1 through 12.
    var naiveDaysSinceYearZero: Int64 {
        var days: Int64 = 0
        for earlier in 0 ..< max(0, year) { days += Self.isLeapYear(earlier) ? 366 : 365 }
        for earlier in 1 ..< max(1, min(month, 13)) { days += Self.daysInMonth(earlier, of: year) }
        return days + day - 1
    }

    var naiveWeekday: Int { Int((naiveDaysSinceYearZero + 6) % 7) }

    var naiveSecondsSince1970: Int64 {
        naiveDaysSinceYearZero * 86_400 + hour * 3_600 + minute * 60 + second - 62_167_219_200
    }

    /// RFC 9110 §5.6.7, by search: from 50 years after receipt, walk back to the first year ending
    /// in `lastTwoDigits` whose date is no later than that limit, field by field.
    func naiveYear(endingIn lastTwoDigits: Int64, received: Fields) -> Int64 {
        let limit = [received.year + 50, received.month, received.day, received.hour, received.minute, received.second]
        var year = received.year + 50
        while true {
            let candidate = [year, month, day, hour, minute, second]
            if (year % 100 + 100) % 100 == lastTwoDigits, !limit.lexicographicallyPrecedes(candidate) {
                return year
            }
            year -= 1
        }
    }
}
