import Foundation

// Shared by every field whose value is or holds an HTTP-date (Retry-After, Last-Modified,
// If-Modified-Since, If-Unmodified-Since), so they read and write dates the same way.
extension Date {
    /// The instant an HTTP-date names, in any of its three forms (RFC 9110 §5.6.7).
    ///
    /// - Parameters:
    ///   - bytes: The date, with no surrounding whitespace.
    ///   - receivedAt: When the date was received, for an RFC 850 date's century.
    /// - Throws: ``MalformedHTTPDate`` when `bytes` is no HTTP-date, or names an instant outside
    ///   the years 0000 through 9999.
    /// - Complexity: O(*n*), where *n* is the number of bytes.
    init(httpDate bytes: ArraySlice<UInt8>, receivedAt: Date) throws(MalformedHTTPDate) {
        let seconds = try GregorianDateTime.secondsSince1970(
            httpDate: bytes,
            receivedAt: GregorianDateTime(secondsSince1970: receivedAt.wholeSecondsSince1970)
        )
        self.init(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// The date an HTTP-date can carry: its fraction of a second dropped, and moved into
    /// 0000-01-01 00:00:00 UTC through 9999-12-31 23:59:59 UTC when it falls outside them.
    ///
    /// - Complexity: O(1).
    var httpDatePrecision: Date {
        Date(timeIntervalSince1970: TimeInterval(secondsSince1970Within(
            GregorianDateTime.earliestSecondsSince1970 ... GregorianDateTime.latestSecondsSince1970
        )))
    }

    /// The date as an IMF-fixdate, the form RFC 9110 §5.6.7 has a sender generate, with its
    /// fraction of a second dropped and a date outside the years 0000 through 9999 written as the
    /// nearer bound.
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

extension [UInt8] {
    /// The bytes without the spaces and horizontal tabs (RFC 9110's OWS) around them.
    var trimmingOptionalWhitespace: ArraySlice<UInt8> {
        let isWhitespace = { (byte: UInt8) in byte == 0x20 || byte == 0x09 }
        guard let first = firstIndex(where: { !isWhitespace($0) }), let last = lastIndex(where: { !isWhitespace($0) }) else { return [] }
        return self[first ... last]
    }
}
