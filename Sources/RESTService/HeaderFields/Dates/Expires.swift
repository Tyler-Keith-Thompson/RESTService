import Foundation
import HTTPTypes

/// The value of an `Expires` header field (RFC 9111 §5.3): the date after which the response is
/// stale.
///
/// RFC 9111 §5.3: "The "Expires" response header field gives the date/time after which the
/// response is considered stale." Its grammar is `Expires = HTTP-date`. "The presence of an
/// Expires header field does not imply that the original resource will change or cease to exist
/// at, before, or after that time."
///
/// A value that isn't an HTTP-date throws ``MalformedHTTPDate``, and §5.3 says what that means:
/// "A cache recipient MUST interpret invalid date formats, especially the value "0", as
/// representing a time in the past (i.e., "already expired")." So a caller treats the error as a
/// response that is already stale, and a missing field as no expiration time at all:
///
/// ```swift
/// let expiresAt: Date?
/// do {
///     expiresAt = try response.headerFields.value(Expires.self, context: receivedAt)?.date
/// } catch {
///     expiresAt = .distantPast
/// }
/// ```
///
/// `max-age` takes precedence: "If a response includes a Cache-Control header field with the
/// max-age directive (Section 5.2.2.1), a recipient MUST ignore the Expires header field." A
/// caller working out freshness reads ``CacheControl/maxAge`` first, and measures the `Expires`
/// date against the response's ``OriginationDate`` as RFC 9111 §4.2.1 does, to cancel the skew
/// between the server's clock and the client's.
public struct Expires: HTTPFieldValue {
    /// The date after which the response is stale, a whole second from 1900-01-01 00:00:00 UTC
    /// through 9999-12-31 23:59:59 UTC.
    public let date: Date
}

extension Expires {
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

    /// Parses an `Expires` field value: an HTTP-date in any of the three forms RFC 9110 §5.6.7 has
    /// a recipient accept.
    ///
    /// The forms are IMF-fixdate (`Thu, 01 Dec 1994 16:00:00 GMT`), RFC 850 (`Thursday, 01-Dec-94
    /// 16:00:00 GMT`) and asctime (`Thu Dec  1 16:00:00 1994`). Spaces and tabs around the value
    /// are ignored; inside it, the grammar is followed exactly: names and `GMT` are case-sensitive,
    /// and the day must exist in its month. The day name needn't be the date's weekday, as the
    /// instant is read from the date, and a four-digit year is any of 0000 through 9999 (RFC 9110
    /// §5.6.7's `year = 4DIGIT`), though a date before 1900 reads as 1900-01-01 00:00:00 UTC, the
    /// earliest RFC 5322 §3.3 lets a sender write (through RFC 9110 §5.6.7), so ``date`` is what
    /// the field sends. A leap second, 23:59:60, reads as the next day's 00:00:00. An RFC 850
    /// date's two-digit year is the latest year with those last two digits that puts the date no
    /// more than 50 years after `context`.
    ///
    /// The field is a single HTTP-date, so an `Expires` field on more than one line, which
    /// ``HTTPTypes/HTTPFields/value(_:context:)`` hands in joined with a comma, throws. That is one
    /// of the two readings RFC 9111 §4.2.1 allows: "When there is more than one value present for a
    /// given directive (e.g., two Expires header field lines or multiple Cache-Control: max-age
    /// directives), either the first occurrence should be used or the response should be
    /// considered stale." Treating the error as already expired, as §5.3 has a cache treat an
    /// invalid date, takes the second.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: When the response arrived. Only an RFC 850 date reads it, for its century.
    /// - Throws: ``MalformedHTTPDate`` when `fieldValue` is no HTTP-date, such as `0` or `-1`, or
    ///   names an instant outside the years 0000 through 9999.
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

    /// `Expires`.
    public static var fieldName: HTTPField.Name { .expires }
}
