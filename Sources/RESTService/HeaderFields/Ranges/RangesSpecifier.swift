import HTTPTypes
internal import Parsing

/// The value of a `Range` request header field (RFC 9110 §14.2): a range unit and the ranges of
/// the representation a GET asks for.
///
/// RFC 9110 §14.2 and §14.1.1 define it:
///
/// > `Range = ranges-specifier`
/// >
/// > `ranges-specifier = range-unit "=" range-set`
/// >
/// > `range-set = 1#range-spec`
///
/// A server that honors it answers 206 Partial Content with those ranges, and one that doesn't
/// answers 200 with the whole representation, so a caller reads the status before the content:
///
/// ```swift
/// let work = client.get(url) {
///     var request = $0
///     request.headerFields.setValue(try RangesSpecifier(unit: .bytes, rangeSet: [
///         .intRange(firstPosition: 500, lastPosition: 999),
///     ]))
///     return request
/// }
/// ```
///
/// Positions are `UInt64`. Equality compares the units ignoring case, as ``RangeUnit`` does, and
/// the ranges in order.
public struct RangesSpecifier: HTTPFieldValue {
    /// The unit the ranges count, such as ``RangeUnit/bytes``.
    public let unit: RangeUnit
    /// The ranges asked for, in the order they were listed; never empty.
    public let rangeSet: [RangeSpecifier]

    /// A `Range` value of `rangeSet`, counted in `unit`.
    ///
    /// RFC 9110 §14.2 has a client that asks for several ranges list them in ascending order,
    /// and not ask for several that would cost more than one range covering them; the order is
    /// kept as given.
    ///
    /// - Parameters:
    ///   - unit: The range unit.
    ///   - rangeSet: The ranges, in order; at least one.
    /// - Throws: ``MalformedRangeRequestField`` when `rangeSet` is empty, an int-range's last
    ///   position is less than its first (RFC 9110 §14.1.1), or an other-range is in a `bytes`
    ///   range set (§14.1.2), is empty, holds a character other than visible ASCII or holds a
    ///   comma, or has the form of an int-range or suffix-range, which it would be read as.
    /// - Complexity: O(*n*), where *n* is the length of the ranges' text in UTF-8.
    public init(unit: RangeUnit, rangeSet: [RangeSpecifier]) throws(MalformedRangeRequestField) {
        // range-set = 1#range-spec (RFC 9110 §14.1.1), and "A ranges-specifier is invalid if it
        // contains any range-spec that is invalid or undefined for the indicated range-unit."
        guard !rangeSet.isEmpty, rangeSet.allSatisfy({ $0.isValid(in: unit) }) else { throw MalformedRangeRequestField() }
        self.unit = unit
        self.rangeSet = rangeSet
    }
}

extension RangesSpecifier {
    /// Parses a `Range` field value, `range-unit "=" range-set` (RFC 9110 §14.2, §14.1.1).
    ///
    /// The unit is a token, followed directly by `=`. The range set is read as RFC 9110 §5.6.1.2
    /// has a recipient read a list: ranges separated by commas, with optional spaces and tabs
    /// around each, and empty elements skipped, so `bytes= 0-999, 4500-5499, -1000` reads. Each
    /// range is an int-range (`500-999`, `9500-`), a suffix-range (`-500`) or, for a unit other
    /// than `bytes`, any other run of visible ASCII characters but a comma, kept as an
    /// other-range. Digits always read as an int-range or suffix-range, leading zeros allowed.
    /// Spaces and tabs around the whole value are ignored.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedRangeRequestField`` when the value breaks the grammar, the range set
    ///   has no ranges, a position or suffix length is greater than `UInt64.max`, an int-range's
    ///   last position is less than its first, or a `bytes` range is an other-range.
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedRangeRequestField) {
        let unit: RangeUnit
        let rangeSet: [RangeSpecifier]
        do {
            // Range = ranges-specifier, ranges-specifier = range-unit "=" range-set (RFC 9110
            // §14.2, §14.1.1), with OWS around the field value (§5.5). The list reads OWS around
            // itself. The string overload of parse appends End(), so a byte after the list that is
            // not a comma throws.
            (unit, rangeSet) = try Parse {
                OptionalWhitespace()
                RangeUnit.parser()
                "=".utf8
                CommaSeparatedList { RangeSpec() }
            }
            .parse(fieldValue)
        } catch {
            throw MalformedRangeRequestField()
        }
        try self.init(unit: unit, rangeSet: rangeSet)
    }

    /// The value as it is sent: the unit as written, `=`, then the ranges in order, separated by a
    /// comma and a space, positions in decimal without leading zeros.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        "\(unit.name)=\(rangeSet.map(\.fieldValue).joined(separator: ", "))"
    }

    /// `Range`.
    public static var fieldName: HTTPField.Name { .range }
}
