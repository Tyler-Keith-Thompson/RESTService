import Foundation
import HTTPTypes

/// The value of an `If-Modified-Since` request header field (RFC 9110 §13.1.3): a GET or HEAD
/// that asks for the representation only if it was modified after this date.
///
/// A server answers a representation that hasn't changed since with 304 Not Modified, which a
/// ``RESTService/RESTService`` request returns as its response rather than throwing. The date is
/// usually a stored response's ``LastModified`` date, which RFC 9110 §13.1.3 calls the most
/// interoperable choice, as the server compares it with its own clock:
///
/// ```swift
/// let work = client.get(url) {
///     var request = $0
///     request.headerFields.setValue(IfModifiedSince(lastModified.date))
///     return request
/// }
/// ```
///
/// A server ignores the field in a request that also has an ``IfNoneMatch`` field (RFC 9110
/// §13.2.2), and in any request whose method is neither GET nor HEAD.
public struct IfModifiedSince: HTTPFieldValue {
    /// The date the representation must have been modified after, a whole second from 1900-01-01
    /// 00:00:00 UTC through 9999-12-31 23:59:59 UTC.
    public let date: Date
}

extension IfModifiedSince {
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

    /// Parses an `If-Modified-Since` field value: an HTTP-date in any of the three
    /// forms RFC 9110 §5.6.7 has a recipient accept.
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
    /// A field value with more than one date, such as a field on more than one line joined with a
    /// comma, throws, as RFC 9110 §13.1.3 has a server ignore one.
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

    /// `If-Modified-Since`.
    public static var fieldName: HTTPField.Name { .ifModifiedSince }
}
