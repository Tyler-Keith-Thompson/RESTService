// The HTTP-date parser is written by hand rather than with DateFormatter or Date.ParseStrategy:
// their behavior depends on locale and differs between Darwin and Linux, neither implements
// RFC 9110's rule for an RFC 850 date's two-digit year, and a parser of plain bytes is
// deterministic and cheap to fuzz.

extension GregorianDateTime {
    /// Parses an HTTP-date (RFC 9110 §5.6.7) in any of its three forms: IMF-fixdate
    /// (`Sun, 06 Nov 1994 08:49:37 GMT`), RFC 850 (`Sunday, 06-Nov-94 08:49:37 GMT`) and asctime
    /// (`Sun Nov  6 08:49:37 1994`).
    ///
    /// Names are case-sensitive, the weekday must be the date's, and the day must exist in its
    /// month. A second of 60 is a leap second, allowed only at 23:59:60 and read as the next
    /// day's 00:00:00. An RFC 850 two-digit year is the latest year with those digits that puts
    /// the date no more than 50 years after `receivedAt`.
    ///
    /// - Parameters:
    ///   - bytes: The date, with no surrounding whitespace.
    ///   - receivedAt: When the date was received, for an RFC 850 date's century.
    /// - Returns: The instant, in seconds since 1970-01-01 00:00:00 UTC.
    /// - Throws: ``MalformedRetryAfter`` when `bytes` is no HTTP-date, or names an instant
    ///   outside the years 0000 through 9999.
    /// - Complexity: O(*n*), where *n* is the number of bytes.
    static func secondsSince1970(httpDate bytes: ArraySlice<UInt8>, receivedAt: GregorianDateTime) throws(MalformedRetryAfter) -> Int64 {
        var parser = HTTPDateParser(bytes: bytes)
        let dayName = parser.letters()
        let weekday: Int
        var date: GregorianDateTime
        if let short = Self.dayNames.firstIndex(where: { $0.utf8.elementsEqual(dayName) }) {
            weekday = short
            if parser.skip(", ") {
                // IMF-fixdate: day-name "," SP day SP month SP year SP time-of-day SP "GMT"
                let day = try parser.number(digits: 2)
                try parser.expect(" ")
                let month = try parser.month()
                try parser.expect(" ")
                let year = try parser.number(digits: 4)
                try parser.expect(" ")
                date = try parser.timeOfDay(year: year, month: month, day: day)
                try parser.expect(" GMT")
            } else {
                // asctime-date: day-name SP month SP ( 2DIGIT / ( SP DIGIT ) ) SP time-of-day SP year
                try parser.expect(" ")
                let month = try parser.month()
                try parser.expect(" ")
                let day = try parser.skip(" ") ? parser.number(digits: 1) : parser.number(digits: 2)
                try parser.expect(" ")
                date = try parser.timeOfDay(year: 0, month: month, day: day)
                try parser.expect(" ")
                date.year = try parser.number(digits: 4)
            }
        } else if let long = Self.longDayNames.firstIndex(where: { $0.utf8.elementsEqual(dayName) }) {
            // rfc850-date: day-name-l "," SP day "-" month "-" 2DIGIT SP time-of-day SP "GMT"
            weekday = long
            try parser.expect(", ")
            let day = try parser.number(digits: 2)
            try parser.expect("-")
            let month = try parser.month()
            try parser.expect("-")
            let lastTwoDigits = try parser.number(digits: 2)
            try parser.expect(" ")
            date = try parser.timeOfDay(year: 0, month: month, day: day)
            try parser.expect(" GMT")
            date.year = date.latestYear(endingIn: lastTwoDigits, notMoreThan50YearsAfter: receivedAt)
        } else {
            throw MalformedRetryAfter()
        }
        guard parser.isAtEnd, date.isValid, date.weekday == weekday else { throw MalformedRetryAfter() }
        // A leap second has no instant of its own; like POSIX time, it is the next second.
        let isLeapSecond = date.second == 60
        date.second = min(date.second, 59)
        let seconds = date.secondsSince1970 + (isLeapSecond ? 1 : 0)
        guard (Self.earliestSecondsSince1970 ... Self.latestSecondsSince1970).contains(seconds) else { throw MalformedRetryAfter() }
        return seconds
    }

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
    fileprivate static let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    fileprivate static let longDayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    fileprivate static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// Whether the month, day and time of day are in range; a second of 60 only at 23:59.
    fileprivate var isValid: Bool {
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
    fileprivate func latestYear(endingIn lastTwoDigits: Int64, notMoreThan50YearsAfter receivedAt: GregorianDateTime) -> Int64 {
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

/// Reads an HTTP-date's bytes from the front.
private struct HTTPDateParser {
    let bytes: ArraySlice<UInt8>
    var index: ArraySlice<UInt8>.Index

    init(bytes: ArraySlice<UInt8>) {
        self.bytes = bytes
        index = bytes.startIndex
    }

    /// Whether every byte has been read.
    var isAtEnd: Bool { index == bytes.endIndex }

    /// The run of ASCII letters at the front, possibly empty.
    mutating func letters() -> ArraySlice<UInt8> {
        let start = index
        while index < bytes.endIndex, bytes[index].isASCIILetter { index += 1 }
        return bytes[start ..< index]
    }

    /// Reads `literal` if the bytes start with it.
    mutating func skip(_ literal: String) -> Bool {
        let rest = bytes[index...]
        guard rest.starts(with: literal.utf8) else { return false }
        index += literal.utf8.count
        return true
    }

    /// Reads `literal`, or throws.
    mutating func expect(_ literal: String) throws(MalformedRetryAfter) {
        guard skip(literal) else { throw MalformedRetryAfter() }
    }

    /// Reads exactly `digits` ASCII digits as a number, or throws.
    mutating func number(digits: Int) throws(MalformedRetryAfter) -> Int64 {
        var value: Int64 = 0
        for _ in 0 ..< digits {
            guard index < bytes.endIndex, let digit = bytes[index].asciiDigitValue else { throw MalformedRetryAfter() }
            value = value * 10 + digit
            index += 1
        }
        return value
    }

    /// Reads a three-letter month name, case-sensitive, as 1 through 12, or throws.
    mutating func month() throws(MalformedRetryAfter) -> Int64 {
        let name = letters()
        guard let month = GregorianDateTime.monthNames.firstIndex(where: { $0.utf8.elementsEqual(name) }) else { throw MalformedRetryAfter() }
        return Int64(month) + 1
    }

    /// Reads `hour ":" minute ":" second`, two digits each, unchecked, into a date with these
    /// year, month and day.
    mutating func timeOfDay(year: Int64, month: Int64, day: Int64) throws(MalformedRetryAfter) -> GregorianDateTime {
        let hour = try number(digits: 2)
        try expect(":")
        let minute = try number(digits: 2)
        try expect(":")
        let second = try number(digits: 2)
        return GregorianDateTime(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    }
}

extension UInt8 {
    fileprivate var isASCIILetter: Bool { (0x41 ... 0x5A).contains(self) || (0x61 ... 0x7A).contains(self) }

    /// The value of an ASCII digit, or nil for any other byte.
    fileprivate var asciiDigitValue: Int64? { (0x30 ... 0x39).contains(self) ? Int64(self - 0x30) : nil }
}

extension Int64 {
    /// The number in decimal, with leading zeros up to `width` digits; never negative here.
    fileprivate func padded(to width: Int) -> String {
        let digits = String(self)
        return String(repeating: "0", count: Swift.max(0, width - digits.count)) + digits
    }
}
