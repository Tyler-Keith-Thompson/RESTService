import Foundation
internal import Parsing

// The HTTP-date grammar is written with swift-parsing because Foundation has no parser that meets
// RFC 9110 §5.6.7. Measured against this parser's tests on macOS and on Linux (swift:6.4), which
// answered alike:
// - Date.HTTPFormatStyle reads IMF-fixdate alone, so it rejects `Sunday, 06-Nov-94 08:49:37 GMT`
//   and `Sun Nov  6 08:49:37 1994`, and it accepts `Fri, 30 Feb 2024 00:00:00 GMT` (as March 1),
//   `Wed, 21 Oct 2015 07:28:00 GMTX` and a trailing newline.
// - DateFormatter (en_US_POSIX, GMT, not lenient) and Date.ParseStrategy, one format per form,
//   accept `Wed, 21 OCT 2015 07:28:00 GMT`, `Thu, 1 Oct 2015 00:00:00 GMT`, a missing `GMT` and
//   doubled spaces, reject year 0000 and the leap second `23:59:60`, and with twoDigitStartDate
//   read `Sunday, 29-Nov-76` as 1976 when received on 2026-11-29, where §5.6.7 gives 2076.
// - Date.ISO8601FormatStyle reads none of the three forms.
// - Each of them reads a date before 1582-10-15 in the Julian calendar, so
//   `Sun, 10 Oct 1582 00:00:00 GMT` comes out ten days late, while the IMF-fixdate formatter
//   (GregorianDateTime) writes the proleptic Gregorian calendar, so a written date would read
//   back as another.
// A parser of plain bytes is also deterministic and cheap to fuzz.

/// Reads an HTTP-date (RFC 9110 §5.6.7) in any of its three forms: IMF-fixdate
/// (`Sun, 06 Nov 1994 08:49:37 GMT`), RFC 850 (`Sunday, 06-Nov-94 08:49:37 GMT`) and asctime
/// (`Sun Nov  6 08:49:37 1994`).
///
/// Names are case-sensitive, and the day must exist in its month. The day name must be one of the
/// form's names but needn't be the date's weekday: the instant is read from the date, as RFC 9110
/// §5.6.7 encourages recipients "to be robust in parsing timestamps". A second of 60 is a leap
/// second, allowed only at 23:59:60 and read as the next day's 00:00:00. A four-digit year is any
/// of 0000 through 9999, as the grammar's `year = 4DIGIT` allows. An RFC 850 two-digit year is the
/// latest year with those digits that puts the date no more than 50 years after ``receivedAt``,
/// and one that lands outside the years 0000 through 9999 fails.
struct HTTPDate: Parser {
    /// When the date was received, for an RFC 850 date's century.
    let receivedAt: Date

    var body: some Parser<Substring.UTF8View, Date> {
        let receivedAt = GregorianDateTime(secondsSince1970: receivedAt.wholeSecondsSince1970)
        // HTTP-date = IMF-fixdate / obs-date, obs-date = rfc850-date / asctime-date. Each
        // alternative fails within its first few dozen bytes, since names are read at most nine
        // letters long, and the day name tells IMF-fixdate and asctime (a short name) from
        // rfc850-date (a long one), so a value is read a bounded number of times.
        return OneOf {
            // IMF-fixdate = day-name "," SP date1 SP time-of-day SP GMT,
            // date1 = day SP month SP year, year = 4DIGIT. Any four digits are read, 0000
            // included: RFC 5322 §3.3's "any numeric year 1900 or later" binds the sender, and
            // §5.6.7 has a recipient be robust. The callers floor what this reads to 1900
            // (`httpDatePrecision`), so a parsed date is one a field can send.
            Parse { (day: Int, month: Int, year: Int, time: TimeOfDay) in
                time.on(year: Int64(year), month: Int64(month), day: Int64(day))
            } with: {
                DayName(names: GregorianDateTime.dayNames)
                ", ".utf8
                Digits(2)
                " ".utf8
                MonthName()
                " ".utf8
                Digits(4)
                " ".utf8
                TimeOfDay.parser()
                " GMT".utf8
            }
            // asctime-date = day-name SP date3 SP time-of-day SP year,
            // date3 = month SP ( 2DIGIT / ( SP DIGIT ) ).
            Parse { (month: Int, day: Int, time: TimeOfDay, year: Int) in
                time.on(year: Int64(year), month: Int64(month), day: Int64(day))
            } with: {
                DayName(names: GregorianDateTime.dayNames)
                " ".utf8
                MonthName()
                " ".utf8
                OneOf {
                    Parse {
                        " ".utf8
                        Digits(1)
                    }
                    Digits(2)
                }
                " ".utf8
                TimeOfDay.parser()
                " ".utf8
                Digits(4)
            }
            // rfc850-date = day-name-l "," SP date2 SP time-of-day SP GMT,
            // date2 = day "-" month "-" 2DIGIT.
            Parse { (day: Int, month: Int, lastTwoDigits: Int, time: TimeOfDay) in
                var date = time.on(year: 0, month: Int64(month), day: Int64(day))
                date.year = date.latestYear(endingIn: Int64(lastTwoDigits), notMoreThan50YearsAfter: receivedAt)
                return date
            } with: {
                DayName(names: GregorianDateTime.longDayNames)
                ", ".utf8
                Digits(2)
                "-".utf8
                MonthName()
                "-".utf8
                Digits(2)
                " ".utf8
                TimeOfDay.parser()
                " GMT".utf8
            }
        }
        .compactMap { $0.httpDateSecondsSince1970.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    }
}

extension GregorianDateTime {
    /// The instant, or `nil` when the month, day or time is out of range, or the instant falls
    /// outside the years 0000 through 9999.
    fileprivate var httpDateSecondsSince1970: Int64? {
        guard isValid else { return nil }
        // A leap second has no instant of its own; like POSIX time, it is the next second.
        var date = self
        let isLeapSecond = date.second == 60
        date.second = min(date.second, 59)
        let seconds = date.secondsSince1970 + (isLeapSecond ? 1 : 0)
        guard (Self.earliestSecondsSince1970 ... Self.latestSecondsSince1970).contains(seconds) else { return nil }
        return seconds
    }
}

/// Reads one of `names`, case-sensitive.
private struct DayName: Parser {
    let names: [String]

    var body: some Parser<Substring.UTF8View, Void> {
        // The run of letters, up to the nine of the longest name ("Wednesday"), is read before it
        // is looked up, so `Sun` doesn't match the start of `Sunday`. Only whether it is a name
        // matters: the instant comes from the date, so a name that isn't the date's weekday is
        // accepted (RFC 9110 §5.6.7 encourages recipients "to be robust in parsing timestamps").
        // RFC 5322 §3.3's "MUST be the day implied by the date" binds the sender, and the
        // formatter always writes the right one.
        Skip {
            Prefix(1 ... 9) { (byte: UInt8) in byte.isASCIILetter }
                .filter { [names] letters in names.contains { $0.utf8.elementsEqual(letters) } }
        }
    }
}

/// Reads a three-letter month name, case-sensitive, as 1 through 12.
private struct MonthName: Parser {
    var body: some Parser<Substring.UTF8View, Int> {
        Prefix(1 ... 3) { (byte: UInt8) in byte.isASCIILetter }
            .compactMap { letters in GregorianDateTime.monthNames.firstIndex { $0.utf8.elementsEqual(letters) }.map { $0 + 1 } }
    }
}

/// A time of day as written, unchecked.
private struct TimeOfDay {
    let hour: Int
    let minute: Int
    let second: Int

    /// Reads `hour ":" minute ":" second`, two digits each (RFC 9110 §5.6.7's time-of-day).
    static func parser() -> some Parser<Substring.UTF8View, TimeOfDay> {
        Parse { (hour: Int, minute: Int, second: Int) in TimeOfDay(hour: hour, minute: minute, second: second) } with: {
            Digits(2)
            ":".utf8
            Digits(2)
            ":".utf8
            Digits(2)
        }
    }

    /// This time on the day `year`, `month` and `day` name.
    func on(year: Int64, month: Int64, day: Int64) -> GregorianDateTime {
        GregorianDateTime(year: year, month: month, day: day, hour: Int64(hour), minute: Int64(minute), second: Int64(second))
    }
}

extension UInt8 {
    fileprivate var isASCIILetter: Bool { (0x41 ... 0x5A).contains(self) || (0x61 ... 0x7A).contains(self) }
}
