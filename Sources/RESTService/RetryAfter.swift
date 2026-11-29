import Foundation
import HTTPTypes

/// The value of a `Retry-After` header field (RFC 9110 §10.2.3): how long a client ought to wait
/// before its next request, as a number of seconds or as a date.
///
/// Read it from a response with ``HTTPTypes/HTTPResponse/retryAfter(receivedAt:)``, parse a field value of your
/// own with ``init(_:context:)``, and turn either into a wait with ``delay(after:)``:
///
/// ```swift
/// if let retryAfter = try response.retryAfter(receivedAt: receivedAt) {
///     try await clock.sleep(for: retryAfter.delay(after: receivedAt))
/// }
/// ```
public enum RetryAfter: HTTPFieldValue {
    /// Wait this many seconds after the response was received.
    case delaySeconds(UInt64)
    /// Wait until this date.
    ///
    /// A parsed date is a whole number of seconds from 0000-01-01 00:00:00 UTC through
    /// 9999-12-31 23:59:59 UTC, the precision and range of an HTTP-date.
    case httpDate(Date)
}

extension RetryAfter {
    /// Parses a `Retry-After` field value: delay-seconds, such as `120`, or an HTTP-date in any of
    /// the three forms RFC 9110 §5.6.7 has a recipient accept.
    ///
    /// The forms of an HTTP-date are IMF-fixdate (`Sun, 06 Nov 1994 08:49:37 GMT`), RFC 850
    /// (`Sunday, 06-Nov-94 08:49:37 GMT`) and asctime (`Sun Nov  6 08:49:37 1994`). Spaces and tabs
    /// around the value are ignored; inside it, the grammar is followed exactly:
    ///
    /// - Delay-seconds is one or more ASCII digits, leading zeros allowed, with no sign, decimal
    ///   point or other base.
    /// - Day and month names are case-sensitive, as is `GMT`, and the separators are the ones
    ///   the form has, single spaces included.
    /// - The day name must be the date's weekday, and the day must exist in its month: February
    ///   29 only in a leap year.
    /// - Hours run 00 through 23, minutes and seconds 00 through 59. A leap second, 23:59:60, is
    ///   accepted and read as the next day's 00:00:00.
    /// - An RFC 850 date's two-digit year is the latest year with those last two digits that puts
    ///   the date no more than 50 years after `context`, comparing the month, day and time of
    ///   day too. Received in 2026, `75` is 2075 and `77` is 1977.
    ///
    /// Delay-seconds greater than 2147483648 (2^31) reads as 2147483648, about 68 years, as
    /// RFC 9111 §1.2.2 has a recipient read a delta-seconds too large to represent, so a long
    /// wait never parses as malformed, and every wait fits the clocks a client sleeps on.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: When the response arrived. Only an RFC 850 date reads it, for its century.
    ///
    /// - Throws: ``MalformedRetryAfter`` when `fieldValue` is neither form, or when its date falls
    ///   outside the years 0000 through 9999.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Date) throws(MalformedRetryAfter) {
        let bytes = Array(fieldValue.utf8).trimmingOptionalWhitespace
        guard let first = bytes.first else { throw MalformedRetryAfter() }
        if first.isASCIIDigit {
            self = try .delaySeconds(Self.delaySeconds(bytes))
        } else {
            let seconds = try GregorianDateTime.secondsSince1970(httpDate: bytes, receivedAt: GregorianDateTime(secondsSince1970: context.wholeSecondsSince1970))
            self = .httpDate(Date(timeIntervalSince1970: TimeInterval(seconds)))
        }
    }

    /// The value as it is sent: delay-seconds in decimal without leading zeros, or the date as an
    /// IMF-fixdate.
    ///
    /// A date's fraction of a second is dropped, and a date before 0000-01-01 00:00:00 UTC or after
    /// 9999-12-31 23:59:59 UTC is written as that bound, so the value always parses.
    ///
    /// - Complexity: O(1).
    public var fieldValue: String {
        switch self {
        case .delaySeconds(let seconds):
            String(seconds)
        case .httpDate(let date):
            GregorianDateTime(secondsSince1970: date.secondsSince1970Within(
                GregorianDateTime.earliestSecondsSince1970 ... GregorianDateTime.latestSecondsSince1970
            )).imfFixdate
        }
    }

    /// How long to wait, counted from `date`.
    ///
    /// Delay-seconds is that many seconds whatever `date` is. An HTTP-date is the time from `date`
    /// to it, or zero when it is not after `date`. Either is at most 2^31 seconds, about 68
    /// years, the bound RFC 9111 §1.2.2 sets on delta-seconds, so a `ContinuousClock` or
    /// `SuspendingClock` can sleep for it.
    ///
    /// - Parameter date: When the wait starts, usually when the response was received.
    /// - Returns: The wait, from zero through 2^31 seconds.
    /// - Complexity: O(1).
    public func delay(after date: Date) -> Duration {
        switch self {
        case .delaySeconds(let seconds):
            return .seconds(min(seconds, Self.maximumDelaySeconds))
        case .httpDate(let retryDate):
            let interval = retryDate.timeIntervalSince(date)
            // NaN fails the comparison too.
            guard interval > 0 else { return .zero }
            let bounded = min(interval, TimeInterval(Self.maximumDelaySeconds))
            let whole = bounded.rounded(.down)
            return .seconds(Int64(whole)) + .seconds(bounded - whole)
        }
    }
}

extension RetryAfter {
    /// `Retry-After`.
    public static var fieldName: HTTPField.Name { .retryAfter }
}

extension RetryAfter {
    // RFC 9111 §1.2.2's 2^31 rather than `UInt64.max`: `ContinuousClock.sleep(for:)` traps ("Not
    // enough bits to represent the passed value") on a Duration whose seconds don't fit an
    // `Int64`, and deadline arithmetic near that bound has limits of its own, so a server's huge
    // value would crash the sleep. 2^31 seconds is far inside both.
    /// The longest wait a value gives, 2^31 seconds.
    fileprivate static let maximumDelaySeconds: UInt64 = 1 << 31

    /// Reads ASCII digits as a number, clamped to 2^31, or throws when one is not a digit.
    fileprivate static func delaySeconds(_ bytes: ArraySlice<UInt8>) throws(MalformedRetryAfter) -> UInt64 {
        var value: UInt64 = 0
        for byte in bytes {
            guard byte.isASCIIDigit else { throw MalformedRetryAfter() }
            // Clamped after each digit, so the value stays far below where multiplying overflows.
            // Every digit is still checked after it saturates, so `99…9x` stays malformed.
            value = min(value * 10 + UInt64(byte - 0x30), maximumDelaySeconds)
        }
        return value
    }
}

extension [UInt8] {
    /// The bytes without the spaces and horizontal tabs (RFC 9110's OWS) around them.
    fileprivate var trimmingOptionalWhitespace: ArraySlice<UInt8> {
        let isWhitespace = { (byte: UInt8) in byte == 0x20 || byte == 0x09 }
        guard let first = firstIndex(where: { !isWhitespace($0) }), let last = lastIndex(where: { !isWhitespace($0) }) else { return [] }
        return self[first ... last]
    }
}

extension UInt8 {
    fileprivate var isASCIIDigit: Bool { (0x30 ... 0x39).contains(self) }
}

extension Date {
    /// Whole seconds since 1970, rounded down, within 10^15 of the epoch either way (about 30
    /// million years), so calendar arithmetic on them cannot overflow; NaN reads as the lower bound.
    fileprivate var wholeSecondsSince1970: Int64 {
        secondsSince1970Within(-1_000_000_000_000_000 ... 1_000_000_000_000_000)
    }

    /// Whole seconds since 1970, rounded down and clamped to `range`; NaN reads as the range's
    /// lower bound.
    fileprivate func secondsSince1970Within(_ range: ClosedRange<Int64>) -> Int64 {
        let seconds = timeIntervalSince1970.rounded(.down)
        guard seconds > Double(range.lowerBound) else { return range.lowerBound }
        guard seconds < Double(range.upperBound) else { return range.upperBound }
        return Int64(seconds)
    }
}
