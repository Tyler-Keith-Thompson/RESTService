import Foundation
internal import Parsing

// The HTTP-date grammar is written with swift-parsing rather than DateFormatter or
// Date.ParseStrategy: their behavior depends on locale and differs between Darwin and Linux,
// neither implements RFC 9110's rule for an RFC 850 date's two-digit year, and a parser of plain
// bytes is deterministic and cheap to fuzz.

/// Reads an HTTP-date (RFC 9110 §5.6.7) in any of its three forms: IMF-fixdate
/// (`Sun, 06 Nov 1994 08:49:37 GMT`), RFC 850 (`Sunday, 06-Nov-94 08:49:37 GMT`) and asctime
/// (`Sun Nov  6 08:49:37 1994`).
///
/// Names are case-sensitive, the weekday must be the date's, and the day must exist in its month.
/// A second of 60 is a leap second, allowed only at 23:59:60 and read as the next day's 00:00:00.
/// An RFC 850 two-digit year is the latest year with those digits that puts the date no more than
/// 50 years after ``receivedAt``. A date outside the years 0000 through 9999 fails.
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
            // date1 = day SP month SP year.
            Parse { (weekday: Int, day: Int, month: Int, year: Int, time: TimeOfDay) in
                NamedDate(weekday: weekday, date: time.on(year: Int64(year), month: Int64(month), day: Int64(day)))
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
            Parse { (weekday: Int, month: Int, day: Int, time: TimeOfDay, year: Int) in
                NamedDate(weekday: weekday, date: time.on(year: Int64(year), month: Int64(month), day: Int64(day)))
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
            Parse { (weekday: Int, day: Int, month: Int, lastTwoDigits: Int, time: TimeOfDay) in
                var date = time.on(year: 0, month: Int64(month), day: Int64(day))
                date.year = date.latestYear(endingIn: Int64(lastTwoDigits), notMoreThan50YearsAfter: receivedAt)
                return NamedDate(weekday: weekday, date: date)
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
        .compactMap { $0.secondsSince1970.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    }
}

/// A date read with the weekday it was written with, not yet checked.
private struct NamedDate {
    let weekday: Int
    let date: GregorianDateTime

    /// The instant, or `nil` when the month, day or time is out of range, the weekday isn't the
    /// date's, or the instant falls outside the years 0000 through 9999.
    var secondsSince1970: Int64? {
        guard date.isValid, date.weekday == weekday else { return nil }
        // A leap second has no instant of its own; like POSIX time, it is the next second.
        var date = date
        let isLeapSecond = date.second == 60
        date.second = min(date.second, 59)
        let seconds = date.secondsSince1970 + (isLeapSecond ? 1 : 0)
        guard (GregorianDateTime.earliestSecondsSince1970 ... GregorianDateTime.latestSecondsSince1970).contains(seconds) else { return nil }
        return seconds
    }
}

/// Reads a day name from `names`, case-sensitive, as its index.
private struct DayName: Parser {
    let names: [String]

    var body: some Parser<Substring.UTF8View, Int> {
        // The run of letters, up to the nine of the longest name ("Wednesday"), is read before it
        // is looked up, so `Sun` doesn't match the start of `Sunday`.
        Prefix(1 ... 9) { (byte: UInt8) in byte.isASCIILetter }
            .compactMap { [names] letters in names.firstIndex { $0.utf8.elementsEqual(letters) } }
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
