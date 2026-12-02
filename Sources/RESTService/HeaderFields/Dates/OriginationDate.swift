import Foundation
import HTTPTypes

// Named for RFC 5322 §3.6.1's `orig-date`, the Internet Message Format's name for the Date
// field's value, which RFC 9110 §6.6.1 borrows: the field "represents the date and time at which
// the message was originated". `Date` would shadow Foundation's type for every importer of
// RESTService, `HTTPDate` already names the internal parser, and `DateField` would invent a
// suffix no other field value has.

/// The value of a `Date` header field (RFC 9110 §6.6.1): when the message was originated, by the
/// sender's clock.
///
/// A response's `Date` is the origin server's clock at the time it generated the response, so
/// other dates the server sends, such as a `Retry-After` date, are best measured against it
/// rather than against the client's clock:
///
/// ```swift
/// let serverDate = (try? response.headerFields.value(OriginationDate.self, context: receivedAt))?.date ?? receivedAt
/// ```
///
/// A response may have no `Date` field: an origin server without a clock MUST NOT generate one,
/// and one with a clock MAY leave it out of 1xx and 5xx responses. A recipient with a clock that
/// receives an invalid `Date` field value MAY replace it with the time the response was received,
/// as the fallback above does for both.
public struct OriginationDate: HTTPFieldValue {
    /// The date the message was originated, a whole second from 1900-01-01 00:00:00 UTC through
    /// 9999-12-31 23:59:59 UTC.
    public let date: Date
}

extension OriginationDate {
    /// A value of `date`, to the second.
    ///
    /// An HTTP-date names a whole second, and RFC 5322 §3.3 (through RFC 9110 §5.6.7) has a sender
    /// write "any numeric year 1900 or later", so `date`'s fraction of a second is dropped, a date
    /// before 1900 becomes 1900-01-01 00:00:00 UTC, and a date after 9999 becomes 9999-12-31
    /// 23:59:59 UTC. That makes ``date`` the instant the field sends and parses back to.
    ///
    /// - Parameter date: The date.
    /// - Complexity: O(1).
    public init(_ date: Date) {
        self.date = date.httpDatePrecision
    }

    /// Parses a `Date` field value: an HTTP-date in any of the three forms RFC 9110 §5.6.7 has a
    /// recipient accept.
    ///
    /// The forms are IMF-fixdate (`Sun, 06 Nov 1994 08:49:37 GMT`), RFC 850 (`Sunday, 06-Nov-94
    /// 08:49:37 GMT`) and asctime (`Sun Nov  6 08:49:37 1994`). Spaces and tabs around the value
    /// are ignored; inside it, the grammar is followed exactly: names and `GMT` are case-sensitive,
    /// and the day must exist in its month. The day name needn't be the date's weekday, as the
    /// instant is read from the date, and a four-digit year is any of 0000 through 9999 (RFC 9110
    /// §5.6.7's `year = 4DIGIT`), though a date before 1900 reads as 1900-01-01 00:00:00 UTC, the
    /// earliest RFC 5322 §3.3 lets a sender write (through RFC 9110 §5.6.7), so ``date`` is what
    /// the field sends. A leap second, 23:59:60, reads as the next day's 00:00:00. An RFC 850
    /// date's two-digit year is the latest year with those last two digits that puts the date no
    /// more than 50 years after `context`.
    ///
    /// The field is a single HTTP-date, so a `Date` field on more than one line, which
    /// ``HTTPTypes/HTTPFields/value(_:context:)`` hands in joined with a comma, throws.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: When the message arrived. Only an RFC 850 date reads it, for its century.
    /// - Throws: ``MalformedHTTPDate`` when `fieldValue` is no HTTP-date, or names an instant
    ///   outside the years 0000 through 9999.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Date) throws(MalformedHTTPDate) {
        date = try Date(httpDate: fieldValue, receivedAt: context)
    }

    /// The value as it is sent: ``date`` as an IMF-fixdate, the form RFC 9110 §5.6.7 has a sender
    /// generate.
    ///
    /// - Complexity: O(1).
    public var fieldValue: String {
        date.imfFixdate
    }

    /// `Date`.
    public static var fieldName: HTTPField.Name { .date }
}
