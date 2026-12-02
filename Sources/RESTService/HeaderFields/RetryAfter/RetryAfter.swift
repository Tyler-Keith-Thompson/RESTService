import Foundation
import HTTPTypes
internal import Parsing

/// The value of a `Retry-After` header field (RFC 9110 §10.2.3): how long a client ought to wait
/// before its next request, as a number of seconds or as a date.
///
/// Read it from a response with ``HTTPTypes/HTTPResponse/retryAfter(receivedAt:)``, or parse a
/// field value of your own with ``init(_:context:)``, and turn either into a wait with
/// ``delay(after:)``. To wait as a response asks, use
/// ``HTTPTypes/HTTPResponse/retryAfterDelay(receivedAt:)``, which measures a date against the
/// response's `Date` field:
///
/// ```swift
/// if let wait = try response.retryAfterDelay(receivedAt: receivedAt) {
///     try await clock.sleep(for: wait)
/// }
/// ```
public enum RetryAfter: HTTPFieldValue {
    /// Wait this many seconds after the response was received.
    case delaySeconds(UInt64)
    /// Wait until this date.
    ///
    /// A parsed date is a whole number of seconds from 1900-01-01 00:00:00 UTC through
    /// 9999-12-31 23:59:59 UTC, the precision and range of an HTTP-date a sender may write
    /// (RFC 5322 §3.3, through RFC 9110 §5.6.7).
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
    /// - The day name must be one of the form's names, but needn't be the date's weekday: the
    ///   instant is read from the date, as RFC 9110 §5.6.7 encourages recipients "to be robust in
    ///   parsing timestamps".
    /// - The day must exist in its month: February 29 only in a leap year.
    /// - A four-digit year is any of 0000 through 9999, as the grammar's `year = 4DIGIT` allows,
    ///   but a date before 1900 reads as 1900-01-01 00:00:00 UTC, the earliest RFC 5322 §3.3 lets
    ///   a sender write (through RFC 9110 §5.6.7), so the date parsed is the one ``fieldValue``
    ///   sends.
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
        do {
            self = try Parse {
                OptionalWhitespace()
                // Retry-After = HTTP-date / delay-seconds (RFC 9110 §10.2.3). An HTTP-date starts
                // with a letter and delay-seconds with a digit, so at most one alternative reads
                // past the first byte.
                OneOf {
                    DeltaSeconds().map(RetryAfter.delaySeconds)
                    // Floored to 1900 as Date(httpDate:receivedAt:) floors it (RFC 5322 §3.3),
                    // so the date parsed is the one fieldValue sends.
                    HTTPDate(receivedAt: context).map { RetryAfter.httpDate($0.httpDatePrecision) }
                }
                OptionalWhitespace()
            }
            .parse(fieldValue)
        } catch {
            throw MalformedRetryAfter()
        }
    }

    /// The value as it is sent: delay-seconds in decimal without leading zeros, or the date as an
    /// IMF-fixdate.
    ///
    /// A date's fraction of a second is dropped, a date before 1900 is written as
    /// `Mon, 01 Jan 1900 00:00:00 GMT`, the earliest RFC 5322 §3.3 lets a sender write (through
    /// RFC 9110 §5.6.7), and a date after 9999 is written as 9999-12-31 23:59:59 UTC, so the value
    /// always parses.
    ///
    /// - Complexity: O(1).
    public var fieldValue: String {
        switch self {
        case .delaySeconds(let seconds):
            String(seconds)
        case .httpDate(let date):
            date.imfFixdate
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
            return .seconds(min(seconds, .maximumDeltaSeconds))
        case .httpDate(let retryDate):
            let interval = retryDate.timeIntervalSince(date)
            // NaN fails the comparison too.
            guard interval > 0 else { return .zero }
            let bounded = min(interval, TimeInterval(UInt64.maximumDeltaSeconds))
            let whole = bounded.rounded(.down)
            return .seconds(Int64(whole)) + .seconds(bounded - whole)
        }
    }
}

extension RetryAfter {
    /// `Retry-After`.
    public static var fieldName: HTTPField.Name { .retryAfter }
}
