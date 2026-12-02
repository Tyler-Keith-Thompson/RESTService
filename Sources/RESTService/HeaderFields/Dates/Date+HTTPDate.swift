import Foundation
internal import Parsing

// Shared by every field whose value is or holds an HTTP-date (Date, Retry-After, Last-Modified,
// If-Modified-Since, If-Unmodified-Since), so they read and write dates the same way.
extension Date {
    /// The instant an HTTP-date names, in any of its three forms (RFC 9110 §5.6.7), with optional
    /// whitespace around it, as `httpDatePrecision` has it.
    ///
    /// A four-digit year is any of 0000 through 9999, but a date before 1900 reads as 1900-01-01
    /// 00:00:00 UTC, the earliest RFC 5322 §3.3 lets a sender write (through RFC 9110 §5.6.7).
    ///
    /// - Parameters:
    ///   - fieldValue: The date.
    ///   - receivedAt: When the date was received, for an RFC 850 date's century.
    /// - Throws: ``MalformedHTTPDate`` when `fieldValue` is no HTTP-date, or names an instant
    ///   outside the years 0000 through 9999.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    init(httpDate fieldValue: String, receivedAt: Date) throws(MalformedHTTPDate) {
        do {
            // RFC 5322 §3.3, which RFC 9110 §5.6.7 defers to for the year: "The year is any
            // numeric year 1900 or later." Any four digits are read, as §5.6.7 has a recipient be
            // robust, but the instant is floored to 1900 as a field built from a date is, so a
            // parsed date is the instant the field sends and parses back to.
            self = try Parse {
                OptionalWhitespace()
                HTTPDate(receivedAt: receivedAt)
                OptionalWhitespace()
            }
            .parse(fieldValue)
            .httpDatePrecision
        } catch {
            throw MalformedHTTPDate()
        }
    }

    /// The date an HTTP-date can carry: its fraction of a second dropped, and moved into
    /// 1900-01-01 00:00:00 UTC through 9999-12-31 23:59:59 UTC when it falls outside them, the
    /// years RFC 5322 §3.3 lets a sender write (through RFC 9110 §5.6.7).
    ///
    /// - Complexity: O(1).
    var httpDatePrecision: Date {
        Date(timeIntervalSince1970: TimeInterval(secondsSince1970Within(
            GregorianDateTime.earliestGeneratedSecondsSince1970 ... GregorianDateTime.latestSecondsSince1970
        )))
    }

    /// The date as an IMF-fixdate, the form RFC 9110 §5.6.7 has a sender generate, as
    /// `httpDatePrecision` has it: its fraction of a second dropped, a date before 1900 written
    /// as `Mon, 01 Jan 1900 00:00:00 GMT` and one after 9999 as `Fri, 31 Dec 9999 23:59:59 GMT`.
    ///
    /// - Complexity: O(1).
    var imfFixdate: String {
        GregorianDateTime(secondsSince1970: httpDatePrecision.wholeSecondsSince1970).imfFixdate
    }

    /// Whole seconds since 1970, rounded down, within 10^15 of the epoch either way (about 30
    /// million years), so calendar arithmetic on them cannot overflow; NaN reads as the lower bound.
    var wholeSecondsSince1970: Int64 {
        secondsSince1970Within(-1_000_000_000_000_000 ... 1_000_000_000_000_000)
    }

    /// Whole seconds since 1970, rounded down and clamped to `range`; NaN reads as the range's
    /// lower bound.
    func secondsSince1970Within(_ range: ClosedRange<Int64>) -> Int64 {
        let seconds = timeIntervalSince1970.rounded(.down)
        guard seconds > Double(range.lowerBound) else { return range.lowerBound }
        guard seconds < Double(range.upperBound) else { return range.upperBound }
        return Int64(seconds)
    }
}
