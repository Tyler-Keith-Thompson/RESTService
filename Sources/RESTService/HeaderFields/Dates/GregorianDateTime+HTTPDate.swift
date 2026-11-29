extension GregorianDateTime {
    /// This instant as an IMF-fixdate, such as `Sun, 06 Nov 1994 08:49:37 GMT`.
    ///
    /// The year is written with four digits, so it must be 0 through 9999.
    ///
    /// - Complexity: O(1).
    var imfFixdate: String {
        let dayName = Self.dayNames[weekday]
        let monthName = Self.monthNames[Int(month) - 1]
        return "\(dayName), \(day.padded(to: 2)) \(monthName) \(year.padded(to: 4)) \(hour.padded(to: 2)):\(minute.padded(to: 2)):\(second.padded(to: 2)) GMT"
    }
}

extension GregorianDateTime {
    static let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let longDayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// Whether the month, day and time of day are in range; a second of 60 only at 23:59.
    var isValid: Bool {
        (1 ... 12).contains(month)
            && (1 ... Self.daysInMonth(month, of: year)).contains(day)
            && (0 ... 23).contains(hour)
            && (0 ... 59).contains(minute)
            && ((0 ... 59).contains(second) || (second == 60 && hour == 23 && minute == 59))
    }

    /// RFC 9110 §5.6.7: a two-digit year that would put the date more than 50 years after it was
    /// received is the most recent past year with those digits. That is the latest year ending in
    /// `lastTwoDigits` whose date, compared field by field, is no later than `receivedAt` with 50
    /// added to its year.
    func latestYear(endingIn lastTwoDigits: Int64, notMoreThan50YearsAfter receivedAt: GregorianDateTime) -> Int64 {
        let limit = GregorianDateTime(
            year: receivedAt.year + 50, month: receivedAt.month, day: receivedAt.day,
            hour: receivedAt.hour, minute: receivedAt.minute, second: receivedAt.second
        )
        let distance = (limit.year - lastTwoDigits) % 100
        let candidate = limit.year - (distance < 0 ? distance + 100 : distance)
        let fields = [month, day, hour, minute, second]
        let limitFields = [limit.month, limit.day, limit.hour, limit.minute, limit.second]
        let isAfterLimit = candidate == limit.year && limitFields.lexicographicallyPrecedes(fields)
        return isAfterLimit ? candidate - 100 : candidate
    }
}

extension Int64 {
    /// The number in decimal, with leading zeros up to `width` digits; never negative here.
    fileprivate func padded(to width: Int) -> String {
        let digits = String(self)
        return String(repeating: "0", count: Swift.max(0, width - digits.count)) + digits
    }
}
