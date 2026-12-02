// The calendar arithmetic is written out (Howard Hinnant's days_from_civil and civil_from_days)
// rather than taken from Foundation's Calendar: it is a few lines of integer arithmetic, gives
// the same answer on every platform for every input, and never allocates, which keeps the
// HTTP-date parser cheap to fuzz. Calendar would be the choice if this ever needed time zones.

/// A date and time of day in the proleptic Gregorian calendar, in UTC, to the second.
///
/// A value built field by field is not checked; ``init(secondsSince1970:)`` always gives a valid
/// one.
struct GregorianDateTime: Hashable, Sendable {
    /// The year, where 0 is 1 BC.
    var year: Int64
    /// The month, 1 for January through 12 for December.
    var month: Int64
    /// The day of the month, from 1.
    var day: Int64
    /// The hour, 0 through 23.
    var hour: Int64
    /// The minute, 0 through 59.
    var minute: Int64
    /// The second, 0 through 59 (60 only in a leap second that a parser has yet to fold).
    var second: Int64
}

extension GregorianDateTime {
    /// The first instant a recipient reads from an HTTP-date: 0000-01-01 00:00:00 UTC, in seconds
    /// since 1970.
    static let earliestSecondsSince1970: Int64 = -62_167_219_200
    /// The first instant a sender may write as an HTTP-date: 1900-01-01 00:00:00 UTC, in seconds
    /// since 1970, as RFC 5322 §3.3 has "any numeric year 1900 or later" (through RFC 9110 §5.6.7).
    static let earliestGeneratedSecondsSince1970: Int64 = -2_208_988_800
    /// The last instant an HTTP-date can name: 9999-12-31 23:59:59 UTC, in seconds since 1970.
    static let latestSecondsSince1970: Int64 = 253_402_300_799

    /// The date and time `secondsSince1970` seconds after 1970-01-01 00:00:00 UTC.
    ///
    /// - Parameter secondsSince1970: Seconds since the epoch, at most 10^15 either way, so
    ///   nothing overflows.
    /// - Complexity: O(1).
    init(secondsSince1970: Int64) {
        let days = secondsSince1970.flooredDivision(by: 86_400)
        let secondOfDay = secondsSince1970 - days * 86_400
        let shifted = days + 719_468
        let era = shifted.flooredDivision(by: 146_097)
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        self.init(
            year: yearOfEra + era * 400 + (month <= 2 ? 1 : 0),
            month: month,
            day: dayOfYear - (153 * shiftedMonth + 2) / 5 + 1,
            hour: secondOfDay / 3_600,
            minute: secondOfDay % 3_600 / 60,
            second: secondOfDay % 60
        )
    }

    /// Days from 1970-01-01 to this date; negative before it.
    ///
    /// - Complexity: O(1).
    var daysSince1970: Int64 {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = shiftedYear.flooredDivision(by: 400)
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// Seconds from 1970-01-01 00:00:00 UTC to this instant; negative before it.
    ///
    /// - Complexity: O(1).
    var secondsSince1970: Int64 {
        daysSince1970 * 86_400 + hour * 3_600 + minute * 60 + second
    }

    /// The day of the week, 0 for Sunday through 6 for Saturday.
    ///
    /// - Complexity: O(1).
    var weekday: Int {
        // 1970-01-01 was a Thursday.
        Int((daysSince1970 + 4).flooredModulo(7))
    }

    /// Whether `year` has a February 29.
    static func isLeapYear(_ year: Int64) -> Bool {
        year.flooredModulo(4) == 0 && (year.flooredModulo(100) != 0 || year.flooredModulo(400) == 0)
    }

    /// The number of days in `month` (1 through 12) of `year`.
    static func daysInMonth(_ month: Int64, of year: Int64) -> Int64 {
        switch month {
        case 2: isLeapYear(year) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }
}

extension Int64 {
    /// The quotient rounded toward negative infinity.
    fileprivate func flooredDivision(by divisor: Int64) -> Int64 {
        let quotient = self / divisor
        return (self % divisor != 0 && (self < 0) != (divisor < 0)) ? quotient - 1 : quotient
    }

    /// The remainder with the divisor's sign.
    fileprivate func flooredModulo(_ divisor: Int64) -> Int64 {
        self - flooredDivision(by: divisor) * divisor
    }
}
