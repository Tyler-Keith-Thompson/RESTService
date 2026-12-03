import HTTPTypes
internal import Parsing

/// The value of an `Accept-Ranges` response header field (RFC 9110 §14.3): the range units the
/// server supports range requests in for the target resource.
///
/// RFC 9110 §14.3 defines it:
///
/// > `Accept-Ranges = acceptable-ranges`
/// >
/// > `acceptable-ranges = 1#range-unit`
///
/// `Accept-Ranges: bytes` advertises byte ranges, and `Accept-Ranges: none` advises against range
/// requests. It is advice only: §14.3 has a client not assume that a later range request gets a
/// partial response, and lets it send one without having seen the field.
///
/// ```swift
/// let units = try response.headerFields.value(AcceptRanges.self)?.units ?? []
/// let mayResume = units.contains(.bytes)
/// ```
///
/// Equality compares the units in order, each ignoring case.
public struct AcceptRanges: HTTPFieldValue {
    /// The range units, in the order they were listed; never empty.
    public let units: [RangeUnit]

    /// An `Accept-Ranges` value of `units`, sent in order.
    ///
    /// - Parameter units: The range units; at least one.
    /// - Throws: ``MalformedRangeRequestField`` when `units` is empty, as `1#range-unit` needs one.
    /// - Complexity: O(1).
    public init(_ units: [RangeUnit]) throws(MalformedRangeRequestField) {
        guard !units.isEmpty else { throw MalformedRangeRequestField() }
        self.units = units
    }
}

extension AcceptRanges {
    /// Parses an `Accept-Ranges` field value, `1#range-unit` (RFC 9110 §14.3).
    ///
    /// Each element is a range unit, a token, kept as it was written. The list is read as
    /// §5.6.1.2 has a recipient read one: elements separated by commas, with optional spaces and
    /// tabs around each, and empty elements skipped. A field on more than one line, joined with a
    /// comma, reads as one list, in order.
    ///
    /// - Parameters:
    ///   - fieldValue: The field's value.
    ///   - context: Nothing; the field's text is all parsing needs.
    /// - Throws: ``MalformedRangeRequestField`` when an element is not a token, two units have no
    ///   comma between them, or the list has no units, as `1#` needs one and empty elements don't
    ///   count (§5.6.1.2).
    /// - Complexity: O(*n*), where *n* is the length of `fieldValue` in UTF-8.
    public init(_ fieldValue: String, context: Void = ()) throws(MalformedRangeRequestField) {
        let units: [RangeUnit]
        do {
            // Accept-Ranges = 1#range-unit (RFC 9110 §14.3), in §5.6.1.2's recipient list form.
            // The string overload of parse appends End(), so a byte after the list that is not a
            // comma throws.
            units = try CommaSeparatedList { RangeUnit.parser() }.parse(fieldValue)
        } catch {
            throw MalformedRangeRequestField()
        }
        try self.init(units)
    }

    /// The value as it is sent: the units in order, as written, separated by a comma and a space.
    ///
    /// - Complexity: O(*n*), where *n* is the length of the result.
    public var fieldValue: String {
        units.map(\.name).joined(separator: ", ")
    }

    /// `Accept-Ranges`.
    public static var fieldName: HTTPField.Name { .acceptRanges }
}
